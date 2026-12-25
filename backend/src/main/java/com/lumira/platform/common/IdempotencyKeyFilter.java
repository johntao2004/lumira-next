package com.lumira.platform.common;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ReadListener;
import jakarta.servlet.ServletException;
import jakarta.servlet.ServletInputStream;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletRequestWrapper;
import jakarta.servlet.http.HttpServletResponse;
import jakarta.servlet.http.HttpSession;
import java.io.BufferedReader;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.SequenceInputStream;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.Principal;
import java.time.Instant;
import java.util.HexFormat;
import java.util.Set;
import java.util.regex.Pattern;
import org.slf4j.MDC;
import org.springframework.core.Ordered;
import org.springframework.core.annotation.Order;
import org.springframework.http.MediaType;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;
import org.springframework.web.util.ContentCachingResponseWrapper;

/**
 * Platform-level HTTP {@code Idempotency-Key} guard for non-idempotent mutating API requests.
 *
 * <p>Runs after Spring Security ({@code -100}) so {@link HttpServletRequest#getUserPrincipal()} is
 * resolved and unauthenticated/CSRF-invalid requests never touch the store. Follows the Stripe
 * idempotency contract:
 *
 * <ul>
 *   <li>Activates only on {@code POST}/{@code PATCH} under {@code /api/} (excluding {@code
 *       /api/auth/}, binary uploads, and form-urlencoded bodies) when {@code Idempotency-Key} is
 *       supplied.
 *   <li>Same key + same request body fingerprint: returns {@code 409} while in-flight, or replays
 *       the cached response with {@code Idempotency-Replayed: true}.
 *   <li>Same key + different request body fingerprint: returns {@code 422} RFC 9457 ProblemDetail.
 *   <li>Transient/auth failures ({@code 401}, {@code 403}, {@code 429}, and {@code 5xx}) release
 *       the slot without caching so callers can safely retry.
 * </ul>
 */
@Component
@Order(Ordered.LOWEST_PRECEDENCE - 100)
public final class IdempotencyKeyFilter extends OncePerRequestFilter {
    public static final String HEADER = "Idempotency-Key";
    public static final String REPLAYED_HEADER = "Idempotency-Replayed";
    static final int MAX_CACHED_BODY_BYTES = 1_048_576;

    private static final Set<String> GUARDED_METHODS = Set.of("POST", "PATCH");
    private static final Pattern VALID_KEY = Pattern.compile("[A-Za-z0-9._:-]{1,255}");

    private final IdempotencyStore store;

    public IdempotencyKeyFilter(IdempotencyStore store) {
        this.store = store;
    }

    @Override
    protected boolean shouldNotFilter(HttpServletRequest request) {
        String method = request.getMethod();
        if (method == null || !GUARDED_METHODS.contains(method.toUpperCase())) {
            return true;
        }
        String path = request.getRequestURI();
        if (path == null || !path.startsWith("/api/") || path.startsWith("/api/auth/")) {
            return true;
        }
        String key = request.getHeader(HEADER);
        if (key == null) {
            return true;
        }
        String contentType = request.getContentType();
        if (contentType != null) {
            String lower = contentType.toLowerCase();
            if (lower.startsWith("multipart/")
                    || lower.startsWith("application/octet-stream")
                    || lower.startsWith("application/x-www-form-urlencoded")) {
                return true;
            }
        }
        return request.getContentLengthLong() > MAX_CACHED_BODY_BYTES;
    }

    @Override
    protected void doFilterInternal(
            HttpServletRequest request, HttpServletResponse response, FilterChain chain)
            throws ServletException, IOException {
        String rawKey = request.getHeader(HEADER);
        if (rawKey == null || !VALID_KEY.matcher(rawKey).matches()) {
            writeProblem(
                    response,
                    400,
                    "Bad Request",
                    "invalidIdempotencyKey",
                    "idempotency-key-invalid",
                    "A0400");
            return;
        }

        // Bounded read prevents chunked requests without Content-Length from exhausting heap.
        ServletInputStream rawStream = request.getInputStream();
        byte[] bounded = readAtMost(rawStream, MAX_CACHED_BODY_BYTES + 1);
        if (bounded.length > MAX_CACHED_BODY_BYTES) {
            chain.doFilter(new PrefixReplayingRequest(request, bounded, rawStream), response);
            return;
        }

        String actor = resolveActor(request);
        String scopedKey =
                actor
                        + "|"
                        + request.getMethod().toUpperCase()
                        + "|"
                        + request.getRequestURI()
                        + "|"
                        + rawKey;
        String fingerprint = sha256Hex(request.getQueryString(), bounded);

        IdempotencyStore.AcquireResult acquired =
                store.tryAcquire(scopedKey, fingerprint, IdempotencyStore.DEFAULT_TTL);

        if (acquired instanceof IdempotencyStore.PayloadMismatch) {
            writeProblem(
                    response,
                    422,
                    "Unprocessable Entity",
                    "idempotencyKeyConflict",
                    "idempotency-conflict",
                    "A0422");
            return;
        }
        if (acquired instanceof IdempotencyStore.InProgress) {
            writeProblem(
                    response,
                    409,
                    "Conflict",
                    "idempotencyInProgress",
                    "idempotency-in-progress",
                    "A0409");
            return;
        }
        if (acquired instanceof IdempotencyStore.Completed completed) {
            IdempotencyStore.CachedResponse cached = completed.response();
            response.setStatus(cached.status());
            if (cached.contentType() != null && !cached.contentType().isBlank()) {
                response.setContentType(cached.contentType());
            }
            response.setHeader(REPLAYED_HEADER, "true");
            if (cached.body().length > 0) {
                response.getOutputStream().write(cached.body());
            }
            return;
        }

        CachedBodyRequest wrappedRequest = new CachedBodyRequest(request, bounded);
        ContentCachingResponseWrapper wrappedResponse = new ContentCachingResponseWrapper(response);
        boolean completed = false;
        try {
            chain.doFilter(wrappedRequest, wrappedResponse);
            int status = wrappedResponse.getStatus();
            byte[] responseBytes = wrappedResponse.getContentAsByteArray();
            if (isCacheableStatus(status) && responseBytes.length <= MAX_CACHED_BODY_BYTES) {
                store.complete(
                        scopedKey,
                        fingerprint,
                        new IdempotencyStore.CachedResponse(
                                status,
                                wrappedResponse.getContentType(),
                                responseBytes,
                                Instant.now()),
                        IdempotencyStore.DEFAULT_TTL);
                completed = true;
            }
            wrappedResponse.copyBodyToResponse();
        } finally {
            if (!completed) {
                store.release(scopedKey, fingerprint);
            }
        }
    }

    private static boolean isCacheableStatus(int status) {
        return status < 500 && status != 401 && status != 403 && status != 429;
    }

    private static byte[] readAtMost(InputStream input, int maxBytes) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream(Math.min(maxBytes, 8192));
        byte[] buf = new byte[8192];
        int remaining = maxBytes;
        while (remaining > 0) {
            int read = input.read(buf, 0, Math.min(buf.length, remaining));
            if (read == -1) {
                break;
            }
            out.write(buf, 0, read);
            remaining -= read;
        }
        return out.toByteArray();
    }

    private static String resolveActor(HttpServletRequest request) {
        Principal principal = request.getUserPrincipal();
        if (principal != null && principal.getName() != null && !principal.getName().isBlank()) {
            return "user:" + principal.getName();
        }
        HttpSession session = request.getSession(false);
        if (session != null && session.getId() != null) {
            return "session:" + session.getId();
        }
        return "anonymous";
    }

    private static String sha256Hex(String query, byte[] body) {
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            if (query != null && !query.isEmpty()) {
                digest.update(query.getBytes(StandardCharsets.UTF_8));
            }
            digest.update((byte) 0);
            digest.update(body);
            return HexFormat.of().formatHex(digest.digest());
        } catch (NoSuchAlgorithmException e) {
            throw new IllegalStateException("SHA-256 unavailable", e);
        }
    }

    private static void writeProblem(
            HttpServletResponse response,
            int status,
            String title,
            String detail,
            String slug,
            String code)
            throws IOException {
        response.setStatus(status);
        response.setContentType(MediaType.APPLICATION_PROBLEM_JSON_VALUE);
        response.setCharacterEncoding(StandardCharsets.UTF_8.name());
        String traceId = MDC.get(RequestCorrelationFilter.MDC_KEY);
        StringBuilder json = new StringBuilder(256);
        json.append("{\"type\":\"")
                .append(ApiExceptionHandler.PROBLEM_TYPE_PREFIX)
                .append(slug)
                .append("\",\"title\":\"")
                .append(title)
                .append("\",\"status\":")
                .append(status)
                .append(",\"detail\":\"")
                .append(detail)
                .append("\",\"code\":\"")
                .append(code)
                .append("\"");
        if (traceId != null && !traceId.isBlank()) {
            json.append(",\"traceId\":\"").append(escapeJson(traceId)).append("\"");
        }
        json.append("}");
        response.getWriter().write(json.toString());
    }

    private static String escapeJson(String value) {
        return value.replace("\\", "\\\\").replace("\"", "\\\"");
    }

    private static final class CachedBodyRequest extends HttpServletRequestWrapper {
        private final byte[] body;

        CachedBodyRequest(HttpServletRequest request, byte[] body) {
            super(request);
            this.body = body;
        }

        @Override
        public ServletInputStream getInputStream() {
            ByteArrayInputStream bais = new ByteArrayInputStream(body);
            return new ServletInputStream() {
                @Override
                public int read() {
                    return bais.read();
                }

                @Override
                public boolean isFinished() {
                    return bais.available() == 0;
                }

                @Override
                public boolean isReady() {
                    return true;
                }

                @Override
                public void setReadListener(ReadListener readListener) {
                    // Synchronous buffered stream; no async read listener required.
                }
            };
        }

        @Override
        public BufferedReader getReader() {
            return new BufferedReader(
                    new InputStreamReader(getInputStream(), StandardCharsets.UTF_8));
        }

        @Override
        public int getContentLength() {
            return body.length;
        }

        @Override
        public long getContentLengthLong() {
            return body.length;
        }
    }

    private static final class PrefixReplayingRequest extends HttpServletRequestWrapper {
        private final InputStream combined;

        PrefixReplayingRequest(HttpServletRequest request, byte[] prefix, InputStream remainder) {
            super(request);
            this.combined = new SequenceInputStream(new ByteArrayInputStream(prefix), remainder);
        }

        @Override
        public ServletInputStream getInputStream() {
            return new ServletInputStream() {
                private boolean finished = false;

                @Override
                public int read() throws IOException {
                    int b = combined.read();
                    if (b == -1) {
                        finished = true;
                    }
                    return b;
                }

                @Override
                public int read(byte[] b, int off, int len) throws IOException {
                    int n = combined.read(b, off, len);
                    if (n == -1) {
                        finished = true;
                    }
                    return n;
                }

                @Override
                public boolean isFinished() {
                    return finished;
                }

                @Override
                public boolean isReady() {
                    return true;
                }

                @Override
                public void setReadListener(ReadListener readListener) {
                    // Synchronous stream; no async read listener required.
                }
            };
        }

        @Override
        public BufferedReader getReader() {
            return new BufferedReader(
                    new InputStreamReader(getInputStream(), StandardCharsets.UTF_8));
        }
    }
}

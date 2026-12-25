package com.lumira.platform.common;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

import jakarta.servlet.FilterChain;
import jakarta.servlet.http.HttpServletResponse;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.concurrent.atomic.AtomicInteger;
import org.junit.jupiter.api.Test;
import org.slf4j.MDC;
import org.springframework.http.MediaType;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.mock.web.MockHttpServletResponse;

class IdempotencyKeyFilterTest {
    private static final Instant BASE = Instant.parse("2026-12-25T10:00:00Z");

    @Test
    void replaysCachedResponseForIdenticalKeyAndPayload() throws Exception {
        var store = new InMemoryIdempotencyStore(Clock.fixed(BASE, ZoneOffset.UTC), 100);
        var filter = new IdempotencyKeyFilter(store);
        var calls = new AtomicInteger();

        FilterChain chain =
                (req, res) -> {
                    int n = calls.incrementAndGet();
                    String body =
                            new String(req.getInputStream().readAllBytes(), StandardCharsets.UTF_8);
                    res.setContentType(MediaType.APPLICATION_JSON_VALUE);
                    ((HttpServletResponse) res).setStatus(201);
                    res.getOutputStream()
                            .write(
                                    ("{\"call\":" + n + ",\"echo\":" + body + "}")
                                            .getBytes(StandardCharsets.UTF_8));
                };

        MockHttpServletRequest firstReq =
                postJson("/api/platform/items", "{\"name\":\"a\"}", "key-001");
        MockHttpServletResponse firstRes = new MockHttpServletResponse();
        filter.doFilter(firstReq, firstRes, chain);

        assertEquals(201, firstRes.getStatus());
        assertNull(firstRes.getHeader(IdempotencyKeyFilter.REPLAYED_HEADER));
        assertEquals("{\"call\":1,\"echo\":{\"name\":\"a\"}}", firstRes.getContentAsString());

        MockHttpServletRequest retryReq =
                postJson("/api/platform/items", "{\"name\":\"a\"}", "key-001");
        MockHttpServletResponse retryRes = new MockHttpServletResponse();
        filter.doFilter(retryReq, retryRes, chain);

        assertEquals(1, calls.get());
        assertEquals(201, retryRes.getStatus());
        assertEquals("true", retryRes.getHeader(IdempotencyKeyFilter.REPLAYED_HEADER));
        assertEquals("{\"call\":1,\"echo\":{\"name\":\"a\"}}", retryRes.getContentAsString());
    }

    @Test
    void returns422ProblemDetailWhenSameKeyUsedWithDifferentPayload() throws Exception {
        var store = new InMemoryIdempotencyStore(Clock.fixed(BASE, ZoneOffset.UTC), 100);
        var filter = new IdempotencyKeyFilter(store);
        FilterChain chain =
                (req, res) -> {
                    ((HttpServletResponse) res).setStatus(200);
                    res.getOutputStream().write("{\"ok\":true}".getBytes(StandardCharsets.UTF_8));
                };

        filter.doFilter(
                postJson("/api/platform/items", "{\"name\":\"a\"}", "key-002"),
                new MockHttpServletResponse(),
                chain);

        MDC.put(RequestCorrelationFilter.MDC_KEY, "trace-conflict-01");
        try {
            MockHttpServletResponse conflictRes = new MockHttpServletResponse();
            filter.doFilter(
                    postJson("/api/platform/items", "{\"name\":\"b\"}", "key-002"),
                    conflictRes,
                    chain);

            assertEquals(422, conflictRes.getStatus());
            assertTrue(
                    conflictRes
                            .getContentType()
                            .startsWith(MediaType.APPLICATION_PROBLEM_JSON_VALUE));
            String body = conflictRes.getContentAsString();
            assertTrue(body.contains("https://errors.lumira.local/problems/idempotency-conflict"));
            assertTrue(body.contains("\"code\":\"A0422\""));
            assertTrue(body.contains("\"traceId\":\"trace-conflict-01\""));
        } finally {
            MDC.remove(RequestCorrelationFilter.MDC_KEY);
        }
    }

    @Test
    void returns409ProblemDetailWhenIdenticalRequestIsStillInFlight() throws Exception {
        var store = new InMemoryIdempotencyStore(Clock.fixed(BASE, ZoneOffset.UTC), 100);
        var filter = new IdempotencyKeyFilter(store);
        MockHttpServletResponse nestedRes = new MockHttpServletResponse();

        FilterChain chain =
                (req, res) -> {
                    filter.doFilter(
                            postJson("/api/platform/items", "{\"name\":\"a\"}", "key-003"),
                            nestedRes,
                            (r2, s2) -> {
                                throw new AssertionError("Concurrent duplicate must not execute");
                            });
                    ((HttpServletResponse) res).setStatus(200);
                };

        MockHttpServletResponse firstRes = new MockHttpServletResponse();
        filter.doFilter(
                postJson("/api/platform/items", "{\"name\":\"a\"}", "key-003"), firstRes, chain);

        assertEquals(200, firstRes.getStatus());
        assertEquals(409, nestedRes.getStatus());
        assertTrue(nestedRes.getContentAsString().contains("idempotency-in-progress"));
        assertTrue(nestedRes.getContentAsString().contains("\"code\":\"A0409\""));
    }

    @Test
    void doesNotCacheServer5xxErrorsSoCallerCanSafelyRetry() throws Exception {
        var store = new InMemoryIdempotencyStore(Clock.fixed(BASE, ZoneOffset.UTC), 100);
        var filter = new IdempotencyKeyFilter(store);
        var calls = new AtomicInteger();

        FilterChain chain =
                (req, res) -> {
                    if (calls.incrementAndGet() == 1) {
                        ((HttpServletResponse) res).setStatus(503);
                    } else {
                        ((HttpServletResponse) res).setStatus(201);
                        res.getOutputStream()
                                .write("{\"recovered\":true}".getBytes(StandardCharsets.UTF_8));
                    }
                };

        MockHttpServletResponse firstRes = new MockHttpServletResponse();
        filter.doFilter(
                postJson("/api/platform/items", "{\"name\":\"a\"}", "key-004"), firstRes, chain);
        assertEquals(503, firstRes.getStatus());

        MockHttpServletResponse retryRes = new MockHttpServletResponse();
        filter.doFilter(
                postJson("/api/platform/items", "{\"name\":\"a\"}", "key-004"), retryRes, chain);
        assertEquals(2, calls.get());
        assertEquals(201, retryRes.getStatus());
        assertEquals("{\"recovered\":true}", retryRes.getContentAsString());
    }

    @Test
    void rejectsMalformedIdempotencyKeyWith400ProblemDetail() throws Exception {
        var store = new InMemoryIdempotencyStore(Clock.fixed(BASE, ZoneOffset.UTC), 100);
        var filter = new IdempotencyKeyFilter(store);
        MockHttpServletResponse res = new MockHttpServletResponse();

        filter.doFilter(
                postJson("/api/platform/items", "{}", "bad key with spaces!"),
                res,
                (r, s) -> {
                    throw new AssertionError("Invalid key must not reach controller");
                });

        assertEquals(400, res.getStatus());
        assertTrue(res.getContentAsString().contains("idempotency-key-invalid"));
        assertTrue(res.getContentAsString().contains("\"code\":\"A0400\""));
    }

    @Test
    void passesThroughWithoutHeaderAndSeparatesActors() throws Exception {
        var store = new InMemoryIdempotencyStore(Clock.fixed(BASE, ZoneOffset.UTC), 100);
        var filter = new IdempotencyKeyFilter(store);
        var calls = new AtomicInteger();
        FilterChain chain =
                (req, res) -> {
                    calls.incrementAndGet();
                    ((HttpServletResponse) res).setStatus(200);
                };

        // No header -> always executes
        MockHttpServletRequest noHeader = new MockHttpServletRequest("POST", "/api/platform/items");
        filter.doFilter(noHeader, new MockHttpServletResponse(), chain);
        filter.doFilter(noHeader, new MockHttpServletResponse(), chain);
        assertEquals(2, calls.get());

        // Different authenticated principals with same key -> isolated
        MockHttpServletRequest alice = postJson("/api/platform/items", "{}", "shared-key");
        alice.setUserPrincipal(() -> "alice");
        MockHttpServletRequest bob = postJson("/api/platform/items", "{}", "shared-key");
        bob.setUserPrincipal(() -> "bob");
        filter.doFilter(alice, new MockHttpServletResponse(), chain);
        filter.doFilter(bob, new MockHttpServletResponse(), chain);
        assertEquals(4, calls.get());

        // Expired entry is evicted and re-executed
        var expiredStore = new InMemoryIdempotencyStore(Clock.fixed(BASE, ZoneOffset.UTC), 100);
        assertTrue(
                expiredStore.tryAcquire("k", "fp", Duration.ZERO)
                        instanceof IdempotencyStore.Acquired);
        assertTrue(
                expiredStore.tryAcquire("k", "fp", Duration.ofHours(1))
                        instanceof IdempotencyStore.Acquired);
    }

    @Test
    void doesNotCacheAuthOrRateLimitFailuresAndSkipsAuthRoutes() throws Exception {
        var store = new InMemoryIdempotencyStore(Clock.fixed(BASE, ZoneOffset.UTC), 100);
        var filter = new IdempotencyKeyFilter(store);
        var calls = new AtomicInteger();

        // Filter must run after Spring Security (-100) so UserPrincipal is resolved
        org.springframework.core.annotation.Order order =
                IdempotencyKeyFilter.class.getAnnotation(
                        org.springframework.core.annotation.Order.class);
        assertTrue(order != null && order.value() > -100);

        // 401 / 403 / 429 must release the slot so caller can retry after auth/CSRF/rate-limit
        // recovery
        for (int transientStatus : new int[] {401, 403, 429}) {
            var attempt = new AtomicInteger();
            FilterChain chain =
                    (req, res) -> {
                        if (attempt.incrementAndGet() == 1) {
                            ((HttpServletResponse) res).setStatus(transientStatus);
                        } else {
                            ((HttpServletResponse) res).setStatus(200);
                        }
                    };
            String key = "transient-" + transientStatus;
            MockHttpServletResponse r1 = new MockHttpServletResponse();
            filter.doFilter(postJson("/api/platform/items", "{}", key), r1, chain);
            assertEquals(transientStatus, r1.getStatus());

            MockHttpServletResponse r2 = new MockHttpServletResponse();
            filter.doFilter(postJson("/api/platform/items", "{}", key), r2, chain);
            assertEquals(200, r2.getStatus());
            assertEquals(2, attempt.get());
        }

        // /api/auth/* routes must pass through without caching
        FilterChain authChain =
                (req, res) -> {
                    calls.incrementAndGet();
                    ((HttpServletResponse) res).setStatus(200);
                };
        filter.doFilter(
                postJson("/api/auth/login", "{}", "auth-key"),
                new MockHttpServletResponse(),
                authChain);
        filter.doFilter(
                postJson("/api/auth/login", "{}", "auth-key"),
                new MockHttpServletResponse(),
                authChain);
        assertEquals(2, calls.get());
    }

    private static MockHttpServletRequest postJson(String path, String json, String key) {
        MockHttpServletRequest req = new MockHttpServletRequest("POST", path);
        req.setContentType(MediaType.APPLICATION_JSON_VALUE);
        req.setContent(json.getBytes(StandardCharsets.UTF_8));
        req.addHeader(IdempotencyKeyFilter.HEADER, key);
        return req;
    }
}

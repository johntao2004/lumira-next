package com.lumira.platform.common;

import java.net.URI;
import org.slf4j.MDC;
import org.springframework.http.HttpStatus;
import org.springframework.http.HttpStatusCode;
import org.springframework.http.ProblemDetail;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.method.annotation.MethodArgumentTypeMismatchException;
import org.springframework.web.server.ResponseStatusException;

/** Return API errors directly instead of forwarding through the protected error route. */
@RestControllerAdvice
public class ApiExceptionHandler {
    public static final String PROBLEM_TYPE_PREFIX = "https://errors.lumira.local/problems/";

    /** Enrich an RFC 9457 ProblemDetail with stable type URI, 5-char macro error code, and traceId. */
    public static ProblemDetail problem(
            HttpStatusCode status, String detail, String slug, String code) {
        ProblemDetail body = ProblemDetail.forStatusAndDetail(status, detail);
        body.setType(URI.create(PROBLEM_TYPE_PREFIX + slug));
        body.setProperty("code", code);
        String traceId = MDC.get(RequestCorrelationFilter.MDC_KEY);
        if (traceId != null && !traceId.isBlank()) {
            body.setProperty("traceId", traceId);
        }
        return body;
    }

    @ExceptionHandler(RateLimitExceededException.class)
    public org.springframework.http.ResponseEntity<ProblemDetail> rateLimit(
            RateLimitExceededException error) {
        String retryAfter = "passwordHashCapacity".equals(error.getMessage()) ? "1" : "60";
        return org.springframework.http.ResponseEntity.status(429)
                .header("Retry-After", retryAfter)
                .body(
                        problem(
                                HttpStatus.TOO_MANY_REQUESTS,
                                error.getMessage(),
                                "rate-limit-exceeded",
                                "A0501"));
    }

    @ExceptionHandler({
        org.springframework.dao.DataAccessException.class,
        org.springframework.transaction.TransactionException.class,
        java.sql.SQLException.class,
        java.io.IOException.class
    })
    public ProblemDetail infrastructure(Exception error) {
        Throwable fenced = error;
        for (int depth = 0; fenced != null && depth < 16; depth++, fenced = fenced.getCause())
            if (fenced instanceof PluginWorkFencedException)
                return problem(
                        HttpStatus.SERVICE_UNAVAILABLE,
                        "moduleUnavailable",
                        "module-unavailable",
                        "B0301");
        if (error instanceof java.io.IOException) {
            Throwable cause = error;
            for (int depth = 0; cause != null && depth < 10; depth++, cause = cause.getCause())
                if (cause instanceof java.net.SocketTimeoutException)
                    return problem(
                            HttpStatus.REQUEST_TIMEOUT,
                            "uploadTimeout",
                            "upload-timeout",
                            "C0101");
        }
        return problem(
                HttpStatus.INTERNAL_SERVER_ERROR,
                "unavailable",
                "service-unavailable",
                "B0001");
    }

    @ExceptionHandler(ImportValidationException.class)
    public ProblemDetail importValidation(ImportValidationException error) {
        var body =
                problem(
                        error.getStatusCode(),
                        error.getReason(),
                        "import-validation-failed",
                        "A0401");
        body.setProperty("issues", error.issues());
        return body;
    }

    @ExceptionHandler(org.springframework.dao.DuplicateKeyException.class)
    public ProblemDetail duplicate(org.springframework.dao.DuplicateKeyException error) {
        return problem(HttpStatus.CONFLICT, "duplicateRecord", "duplicate-record", "A0409");
    }

    @ExceptionHandler(ResponseStatusException.class)
    public org.springframework.http.ResponseEntity<ProblemDetail> status(
            ResponseStatusException error) {
        int codeValue = error.getStatusCode().value();
        ProblemDetail body =
                problem(
                        error.getStatusCode(),
                        error.getReason() == null ? "Request failed" : error.getReason(),
                        slugForStatus(codeValue),
                        macroCodeForStatus(codeValue));
        var response = org.springframework.http.ResponseEntity.status(error.getStatusCode());
        if ("passwordHashCapacity".equals(error.getReason())) response.header("Retry-After", "1");
        return response.body(body);
    }

    @ExceptionHandler(org.springframework.http.converter.HttpMessageNotReadableException.class)
    public ProblemDetail invalidBody(
            org.springframework.http.converter.HttpMessageNotReadableException error) {
        return problem(HttpStatus.BAD_REQUEST, "invalidRequest", "invalid-request", "A0400");
    }

    @ExceptionHandler(MethodArgumentTypeMismatchException.class)
    public ProblemDetail invalidParameter(MethodArgumentTypeMismatchException error) {
        return problem(HttpStatus.BAD_REQUEST, "invalidRequest", "invalid-request", "A0400");
    }

    @ExceptionHandler({
        org.springframework.web.bind.MissingServletRequestParameterException.class,
        org.springframework.web.bind.MissingRequestHeaderException.class,
        org.springframework.web.multipart.support.MissingServletRequestPartException.class,
        org.springframework.web.bind.MethodArgumentNotValidException.class
    })
    public ProblemDetail missingRequest(Exception error) {
        return problem(HttpStatus.BAD_REQUEST, "invalidRequest", "invalid-request", "A0400");
    }

    @ExceptionHandler(org.springframework.web.HttpMediaTypeNotSupportedException.class)
    public ProblemDetail unsupportedMedia(
            org.springframework.web.HttpMediaTypeNotSupportedException error) {
        return problem(
                HttpStatus.UNSUPPORTED_MEDIA_TYPE,
                "invalidRequest",
                "unsupported-media-type",
                "A0415");
    }

    private static String slugForStatus(int status) {
        return switch (status) {
            case 400 -> "bad-request";
            case 401 -> "unauthorized";
            case 403 -> "forbidden";
            case 404 -> "not-found";
            case 408 -> "request-timeout";
            case 409 -> "conflict";
            case 413 -> "payload-too-large";
            case 415 -> "unsupported-media-type";
            case 422 -> "unprocessable-entity";
            case 429 -> "rate-limit-exceeded";
            case 502 -> "bad-gateway";
            case 503 -> "service-unavailable";
            case 504 -> "gateway-timeout";
            default -> status >= 500 ? "internal-error" : "client-error";
        };
    }

    private static String macroCodeForStatus(int status) {
        return switch (status) {
            case 400 -> "A0400";
            case 401 -> "A0200";
            case 403 -> "A0300";
            case 404 -> "A0404";
            case 408 -> "C0101";
            case 409 -> "A0409";
            case 413 -> "A0413";
            case 415 -> "A0415";
            case 422 -> "A0422";
            case 429 -> "A0501";
            case 502, 504 -> "C0001";
            case 503 -> "B0301";
            default -> status >= 500 ? "B0001" : "A0001";
        };
    }
}

package com.lumira.platform.common;

import java.time.Duration;
import java.time.Instant;

/**
 * Storage contract for platform-level HTTP {@code Idempotency-Key} replay and concurrency control.
 *
 * <p>Default deployments use {@link InMemoryIdempotencyStore}; clustered deployments may provide a
 * database or Redis-backed bean to override it via {@code @ConditionalOnMissingBean}.
 */
public interface IdempotencyStore {
    Duration DEFAULT_TTL = Duration.ofHours(24);

    /** Outcome of attempting to acquire an idempotency slot before executing a mutating request. */
    sealed interface AcquireResult permits Acquired, InProgress, Completed, PayloadMismatch {}

    /**
     * Caller acquired the slot and must execute the request, then call {@link #complete} or {@link
     * #release}.
     */
    record Acquired() implements AcquireResult {}

    /** Another concurrent request with the same key and fingerprint is currently executing. */
    record InProgress() implements AcquireResult {}

    /** A prior request with the same key and fingerprint already finished; replay its response. */
    record Completed(CachedResponse response) implements AcquireResult {}

    /** A prior or in-flight request used the same key with a different payload fingerprint. */
    record PayloadMismatch() implements AcquireResult {}

    /** Immutable HTTP response snapshot cached for safe replay. */
    record CachedResponse(int status, String contentType, byte[] body, Instant createdAt) {}

    AcquireResult tryAcquire(String scopedKey, String requestFingerprint, Duration ttl);

    void complete(
            String scopedKey, String requestFingerprint, CachedResponse response, Duration ttl);

    void release(String scopedKey, String requestFingerprint);
}

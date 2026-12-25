package com.lumira.platform.common;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.Iterator;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import org.springframework.boot.autoconfigure.condition.ConditionalOnMissingBean;
import org.springframework.stereotype.Component;

/**
 * Bounded, TTL-enforcing in-memory {@link IdempotencyStore} default for single-node deployments.
 *
 * <p>Backed by a thread-safe map with atomic slot acquisition and lazy/capacity-bounded eviction so
 * memory stays strictly capped even under high traffic.
 */
@Component
@ConditionalOnMissingBean(IdempotencyStore.class)
public final class InMemoryIdempotencyStore implements IdempotencyStore {
    private static final int MAX_ENTRIES = 10_000;

    private final Clock clock;
    private final int maxEntries;
    private final ConcurrentHashMap<String, Entry> entries = new ConcurrentHashMap<>();

    public InMemoryIdempotencyStore() {
        this(Clock.systemUTC(), MAX_ENTRIES);
    }

    InMemoryIdempotencyStore(Clock clock, int maxEntries) {
        this.clock = clock;
        this.maxEntries = Math.max(16, maxEntries);
    }

    @Override
    public AcquireResult tryAcquire(String scopedKey, String requestFingerprint, Duration ttl) {
        Instant now = clock.instant();
        Instant expiresAt = now.plus(ttl == null || ttl.isNegative() ? DEFAULT_TTL : ttl);
        if (entries.size() >= maxEntries) {
            evictExpired(now);
            if (entries.size() >= maxEntries) {
                evictOldest();
            }
        }
        final AcquireResult[] outcome = new AcquireResult[1];
        entries.compute(
                scopedKey,
                (key, existing) -> {
                    if (existing == null || !existing.expiresAt.isAfter(now)) {
                        outcome[0] = new Acquired();
                        return Entry.inFlight(requestFingerprint, now, expiresAt);
                    }
                    if (!existing.fingerprint.equals(requestFingerprint)) {
                        outcome[0] = new PayloadMismatch();
                        return existing;
                    }
                    if (existing.response != null) {
                        outcome[0] = new Completed(existing.response);
                        return existing;
                    }
                    outcome[0] = new InProgress();
                    return existing;
                });
        return outcome[0];
    }

    @Override
    public void complete(
            String scopedKey, String requestFingerprint, CachedResponse response, Duration ttl) {
        Instant now = clock.instant();
        Instant expiresAt = now.plus(ttl == null || ttl.isNegative() ? DEFAULT_TTL : ttl);
        entries.compute(
                scopedKey,
                (key, existing) -> {
                    if (existing != null && !existing.fingerprint.equals(requestFingerprint)) {
                        return existing;
                    }
                    return Entry.completed(requestFingerprint, response, now, expiresAt);
                });
    }

    @Override
    public void release(String scopedKey, String requestFingerprint) {
        entries.computeIfPresent(
                scopedKey,
                (key, existing) ->
                        existing.response == null && existing.fingerprint.equals(requestFingerprint)
                                ? null
                                : existing);
    }

    private void evictExpired(Instant now) {
        entries.entrySet().removeIf(e -> !e.getValue().expiresAt.isAfter(now));
    }

    private void evictOldest() {
        String oldestKey = null;
        Instant oldestTime = null;
        Iterator<Map.Entry<String, Entry>> it = entries.entrySet().iterator();
        while (it.hasNext()) {
            Map.Entry<String, Entry> e = it.next();
            if (oldestTime == null || e.getValue().createdAt.isBefore(oldestTime)) {
                oldestTime = e.getValue().createdAt;
                oldestKey = e.getKey();
            }
        }
        if (oldestKey != null) {
            entries.remove(oldestKey);
        }
    }

    private record Entry(
            String fingerprint, CachedResponse response, Instant createdAt, Instant expiresAt) {
        static Entry inFlight(String fingerprint, Instant createdAt, Instant expiresAt) {
            return new Entry(fingerprint, null, createdAt, expiresAt);
        }

        static Entry completed(
                String fingerprint,
                CachedResponse response,
                Instant createdAt,
                Instant expiresAt) {
            return new Entry(fingerprint, response, createdAt, expiresAt);
        }
    }
}

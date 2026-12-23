/**
 * ============================================================================
 * FILE:        src/main/java/com/fraudengine/platform/security/PostgresReadAdmission.java
 * CONTEXT:     platform
 * LAYER:       infrastructure
 * PURPOSE:     Combine cross-node PostgreSQL rate limits with a non-queued local read concurrency bound.
 * ----------------------------------------------------------------------------
 * OWNER:       Fraud Investigation Engineering
 * SINCE:       week-33
 * RELATED:     ADR-001, ADR-002, curriculum week 33
 * ----------------------------------------------------------------------------
 * NOTES:
 *   - Caller identity comes only from CurrentCaller; bucket names are fixed server constants.
 *   - Nested synchronous read layers consume one permit; no request is queued behind a semaphore.
 *   - Rate rows expire through bounded scheduled cleanup; no auth token or OTP data is persisted.
 * ============================================================================
 */
package com.fraudengine.platform.security;
import com.fraudengine.platform.api.*;
import io.micrometer.core.instrument.MeterRegistry;
import java.time.Instant;
import java.util.concurrent.Semaphore;
import java.util.function.Supplier;
import org.springframework.stereotype.Component;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.Scheduled;

@Component
public class PostgresReadAdmission implements ReadAdmission {
    private final JdbcTemplate jdbc;
    private final CurrentCaller identity;
    private final Semaphore permits;
    private final int readLimit,launchLimit;
    private final ThreadLocal<Boolean> nested=new ThreadLocal<>();
    private final MeterRegistry meters;
    private final org.springframework.transaction.support.TransactionTemplate rateTransaction;
    public PostgresReadAdmission(JdbcTemplate jdbc,CurrentCaller identity,MeterRegistry meters,org.springframework.transaction.PlatformTransactionManager transactions,
        @Value("${platform.admission.maximum-concurrent-reads:4}")int maximum,
        @Value("${platform.rate-limit.reads-per-minute:120}")int readLimit,
        @Value("${platform.rate-limit.launches-per-minute:20}")int launchLimit) {
        if(maximum<1||maximum>32||readLimit<1||readLimit>10000||launchLimit<1||launchLimit>1000)throw new IllegalArgumentException("Invalid admission bounds");
        this.rateTransaction=new org.springframework.transaction.support.TransactionTemplate(transactions);
        rateTransaction.setPropagationBehavior(org.springframework.transaction.TransactionDefinition.PROPAGATION_REQUIRES_NEW);rateTransaction.setTimeout(3);
        this.jdbc=jdbc;this.identity=identity;this.meters=meters;this.readLimit=readLimit;this.launchLimit=launchLimit;permits=new Semaphore(maximum);
    }
    @Override public <T>T call(Supplier<T> read) {
        if(Boolean.TRUE.equals(nested.get()))return read.get();
        var caller=identity.requireAuthenticated();
        if(!caller.hasPermission(Permission.READ_EVIDENCE)&&!caller.hasPermission(Permission.READ_GLOBAL_EVIDENCE))throw new AccessDeniedException();
        requireRate(caller.subject(),"rag-read",readLimit);
        if(!permits.tryAcquire()){meters.counter("fraud.admission.rejected","reason","concurrency").increment();throw new CapacityRejectedException(1);}
        nested.set(true);
        try {return read.get();}finally {nested.remove();permits.release();}
    }
    @Override public void requireLaunchBudget() {
        var caller=identity.requireAuthenticated();if(!caller.hasPermission(Permission.PROPOSE_ACTION))throw new AccessDeniedException();
        requireRate(caller.subject(),"investigation-launch",launchLimit);
    }
    private void requireRate(String subject,String budget,int limit) {
        var accepted=rateTransaction.execute(status->jdbc.query("INSERT INTO platform.rate_buckets VALUES (?,?,date_trunc('minute',now()),1) ON CONFLICT(subject,budget,window_start) DO UPDATE SET used=platform.rate_buckets.used+1 WHERE platform.rate_buckets.used<? RETURNING used",(row,n)->row.getInt(1),subject,budget,limit));
        if(accepted.isEmpty()){meters.counter("fraud.admission.rejected","reason","rate").increment();throw new CapacityRejectedException((int)(60-Instant.now().getEpochSecond()%60));}
    }
    @Scheduled(fixedDelay=60000) public void expireOldWindows() {
        jdbc.update("DELETE FROM platform.rate_buckets WHERE ctid IN (SELECT ctid FROM platform.rate_buckets WHERE window_start<now()-interval '10 minutes' LIMIT 10000)");
    }
}

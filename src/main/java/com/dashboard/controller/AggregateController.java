package com.dashboard.controller;

import com.dashboard.service.AggregateService;
import com.dashboard.service.AggregatesCache;
import com.dashboard.service.OrderService;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.StructuredTaskScope;

@RestController
@RequestMapping("/api/aggregates")
@RequiredArgsConstructor
public class AggregateController {

    private final AggregateService aggregateService;
    private final AggregatesCache aggregatesCache;

    @GetMapping
    public ResponseEntity<?> get(
            @RequestParam String from,
            @RequestParam String to,
            @RequestParam(required = false) String q,
            @RequestParam(required = false) String status,
            @RequestParam(required = false) String regionCode,
            @RequestParam(required = false) BigDecimal minTotal,
            @RequestParam(required = false) BigDecimal maxTotal,
            @RequestParam(required = false) Integer topCategories,
            @RequestParam(defaultValue = "true") boolean includeData,
            @RequestParam(defaultValue = "true") boolean includeTotal) throws Exception {

        boolean noFilters = (q == null || q.isBlank())
                && (status == null || status.isBlank())
                && (regionCode == null || regionCode.isBlank())
                && minTotal == null && maxTotal == null;
        int topN = topCategories != null ? topCategories : 5;

        if (noFilters && includeData && includeTotal) {
            var cached = aggregatesCache.get(AggregatesCache.key(from, to, topN));
            if (cached.isPresent()) return ResponseEntity.ok(cached.get());
        }

        // StructuredTaskScope (JDK 25+ preview, JEP 505): fork both queries on virtual threads.
        // open() returns a scope that waits for all subtasks; check states after join().
        Object data;
        Long totalOrders;
        try (var scope = StructuredTaskScope.open()) {
            var dataTask = includeData
                    ? scope.fork(() -> (Object) aggregateService.getDailyAggregates(
                            from, to, q, status, regionCode, minTotal, maxTotal, topCategories))
                    : null;
            var totalTask = includeTotal
                    ? scope.fork(() -> aggregateService.getExactTotal(
                            from, to, q, status, regionCode, minTotal, maxTotal))
                    : null;

            scope.join();

            if (dataTask != null && dataTask.state() == StructuredTaskScope.Subtask.State.FAILED) {
                Throwable ex = dataTask.exception();
                throw ex instanceof RuntimeException re ? re : new RuntimeException(ex);
            }
            if (totalTask != null && totalTask.state() == StructuredTaskScope.Subtask.State.FAILED) {
                Throwable ex = totalTask.exception();
                throw ex instanceof RuntimeException re ? re : new RuntimeException(ex);
            }

            data = dataTask != null ? dataTask.get() : null;
            totalOrders = totalTask != null ? totalTask.get() : null;
        }

        Map<String, Object> body = new HashMap<>();
        if (includeData) body.put("data", data);
        if (includeTotal) {
            long raw = totalOrders;
            body.put("totalOrders", OrderService.adjustCount(raw));
            body.put("totalOrdersApproximate", OrderService.isApproximateCount(raw));
        }

        if (noFilters && includeData && includeTotal) {
            aggregatesCache.put(AggregatesCache.key(from, to, topN), body);
        }

        return ResponseEntity.ok(body);
    }
}

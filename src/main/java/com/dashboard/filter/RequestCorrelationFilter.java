package com.dashboard.filter;

import com.dashboard.config.RequestScope;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.util.UUID;

/**
 * Binds a UUID correlation ID to each request via ScopedValue (JDK 25, standard).
 * Child virtual threads forked within the request automatically inherit the binding —
 * no explicit passing, no ThreadLocal.remove() required.
 */
@Slf4j
@Component
public class RequestCorrelationFilter extends OncePerRequestFilter {

    @Override
    protected void doFilterInternal(HttpServletRequest request,
                                    HttpServletResponse response,
                                    FilterChain chain) throws ServletException, IOException {
        String id = UUID.randomUUID().toString();
        response.setHeader("X-Request-Id", id);
        long start = System.currentTimeMillis();
        try {
            ScopedValue.where(RequestScope.REQUEST_ID, id).call(() -> {
                chain.doFilter(request, response);
                return null;
            });
        } catch (Exception e) {
            throw new ServletException(e);
        } finally {
            log.debug("req={} {} {} {}ms",
                    id, request.getMethod(), request.getRequestURI(),
                    System.currentTimeMillis() - start);
        }
    }
}

package com.dashboard.config;

// ScopedValue (JDK 25, standard): immutable per-call-tree binding that virtual
// threads inherit automatically — no ThreadLocal.remove() needed, no leak risk.
public final class RequestScope {

    public static final ScopedValue<String> REQUEST_ID = ScopedValue.newInstance();

    private RequestScope() {}
}

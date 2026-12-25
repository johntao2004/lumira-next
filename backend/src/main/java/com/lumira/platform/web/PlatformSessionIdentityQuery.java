package com.lumira.platform.web;

import java.util.List;
import java.util.Optional;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

/** Read-only identity queries required by the authenticated session bootstrap endpoint. */
@Repository
public class PlatformSessionIdentityQuery {
    private final JdbcClient jdbc;

    public PlatformSessionIdentityQuery(JdbcClient jdbc) {
        this.jdbc = jdbc;
    }

    public Optional<String> findEnabledDisplayName(String username) {
        return jdbc.sql(
                        "SELECT display_name FROM platform_user WHERE username=:username AND enabled=true")
                .param("username", username)
                .query(String.class)
                .optional();
    }

    public List<String> findEnabledGlobalAuthorities(String username) {
        return jdbc.sql(
                        "SELECT a.authority FROM platform_global_authority a JOIN platform_user u ON u.id=a.user_id WHERE u.username=:username AND u.enabled ORDER BY a.authority")
                .param("username", username)
                .query(String.class)
                .list();
    }
}

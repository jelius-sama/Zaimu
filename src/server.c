/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#include "socket/uds.h"
#define FIO_EXTERN
#define FIO_EXTERN_COMPLETE
#define FIO_HTTP
#include "fio-stl.h"
#include "shim.h"
#include <stdlib.h>
#include <unistd.h>

static HttpRouteHandler app_handler = NULL;
static fio_io_async_s bg_worker_queue = {0};
static bool bg_worker_attached = false;

static inline void on_http_request(fio_http_s *req) {
    if (!app_handler)
        return;

    fio_str_info_s method = fio_http_method(req);
    fio_str_info_s path = fio_http_path(req);

    String m = {method.buf, method.len};
    String p = {path.buf, path.len};

    size_t body_len = fio_http_body_length(req);
    char *body_data = NULL;
    size_t actual_len = 0;

    if (body_len > 0) {
        fio_str_info_s body_info = fio_http_body_read(req, body_len);
        if (body_info.buf && body_info.len > 0) {
            body_data = body_info.buf;
            actual_len = body_info.len;
        }
    }

    String b = {body_data, actual_len};
    app_handler((HttpRequest *)req, m, p, b);
}

static inline void server_start(const char *host, const uint16_t port,
                                HttpRouteHandler handler) {
    app_handler = handler;

    char port_buf[6];
    char *p = port_buf + sizeof(port_buf);
    uint16_t tmp_port = port;
    do {
        *--p = '0' + (tmp_port % 10);
        tmp_port /= 10;
    } while (tmp_port > 0);
    const size_t port_len = (port_buf + sizeof(port_buf)) - p;

    // 7 for "http://", 1 for ":", 1 for '\0'
    const size_t host_len = strlen(host);
    const size_t total_len = 7 + host_len + 1 + port_len + 1;
    char binding[total_len];

    memcpy(binding, "http://", 7);
    memcpy(binding + 7, host, host_len);
    binding[7 + host_len] = ':';
    memcpy(binding + 7 + host_len + 1, p, port_len);
    binding[total_len - 1] = '\0';

    fio_http_listen(binding, .on_http = on_http_request);
    fio_io_start(0);
}

static void run_on_worker_thread(void *udata1, void *udata2) {
    (void)udata2;
    ScheduledTaskFn task = (ScheduledTaskFn)udata1;
    if (task) {
        task();
    }
}

static int run_periodic_on_worker_thread(void *udata1, void *udata2) {
    (void)udata2;
    ScheduledTaskFn task = (ScheduledTaskFn)udata1;
    if (task) {
        task();
    }
    return 0; // Keep repeating indefinitely
}

void server_schedule_periodic(uint64_t interval_ms, ScheduledTaskFn task) {
    if (!task)
        return;

    if (!bg_worker_attached) {
        fio_io_async_attach(&bg_worker_queue, 1);
        bg_worker_attached = true;
    }

    // Enqueue startup run onto the async worker queue
    fio_io_async(&bg_worker_queue, run_on_worker_thread, (void *)task, NULL);

    // Repeat every interval_ms directly on the async worker queue
    fio_io_async_every(&bg_worker_queue, .fn = run_periodic_on_worker_thread,
                       .udata1 = (void *)task, .every = interval_ms,
                       .repetitions = -1);
}

void server_enqueue_async(void (*fn)(void *, void *), void *udata1,
                          void *udata2) {
    if (!fn)
        return;

    if (!bg_worker_attached) {
        fio_io_async_attach(&bg_worker_queue, 1);
        bg_worker_attached = true;
    }

    fio_io_async(&bg_worker_queue, fn, udata1, udata2);
}

static inline void server_send_data(HttpRequest *req, uint16_t status,
                                    const char *content_type, const void *data,
                                    size_t len) {
    fio_http_s *fio_req = (fio_http_s *)req;
    fio_http_status_set(fio_req, status);
    fio_http_response_header_set(fio_req, FIO_STR_INFO1("content-type"),
                                 FIO_STR_INFO1(content_type));

    void *copy = malloc(len ? len : 1);
    if (!copy)
        return; /* TODO: Handle allocation failure. */

    if (len)
        memcpy(copy, data, len);

    fio_http_write(fio_req, .buf = copy, .len = len, .finish = 1,
                   .dealloc = free);
}

static inline void server_send_json(HttpRequest *req, uint16_t status,
                                    const void *data, size_t len) {
    server_send_data(req, status, "application/json; charset=utf-8", data, len);
}

static inline void server_send_text(HttpRequest *req, uint16_t status,
                                    const char *text) {
    server_send_data(req, status, "text/plain; charset=utf-8", text,
                     strlen(text));
}

static inline void server_send_html(HttpRequest *req, uint16_t status,
                                    const char *html) {
    server_send_data(req, status, "text/html; charset=utf-8", html,
                     strlen(html));
}

static inline void server_send_bytes(HttpRequest *req, uint16_t status,
                                     const void *data, size_t len,
                                     const char *mime) {
    if (mime == NULL) {
        server_send_data(req, status, "application/octet-stream", data, len);
    } else {
        server_send_data(req, status, mime, data, len);
    }
}

static inline void server_send_static_bytes(HttpRequest *req, uint16_t status,
                                            const void *data, size_t len,
                                            const char *mime) {
    fio_http_s *fio_req = (fio_http_s *)req;
    fio_http_status_set(fio_req, status);
    fio_http_response_header_set(
        fio_req, FIO_STR_INFO1("content-type"),
        FIO_STR_INFO1(mime ? mime : "application/octet-stream"));

    fio_http_write(fio_req, .buf = (void *)data, .len = len, .copy = 0,
                   .dealloc = NULL, .finish = 1);
}

static inline int hex_val(char c) {
    if (c >= '0' && c <= '9')
        return c - '0';
    if (c >= 'a' && c <= 'f')
        return c - 'a' + 10;
    if (c >= 'A' && c <= 'F')
        return c - 'A' + 10;
    return -1;
}

static inline size_t url_decode(char *dst, const char *src, size_t len) {
    size_t out = 0;
    for (size_t i = 0; i < len; i++) {
        if (src[i] == '+') {
            dst[out++] = ' ';
        } else if (src[i] == '%' && i + 2 < len) {
            int hi = hex_val(src[i + 1]);
            int lo = hex_val(src[i + 2]);
            if (hi >= 0 && lo >= 0) {
                dst[out++] = (char)((hi << 4) | lo);
                i += 2;
                continue;
            }
            dst[out++] = src[i];
        } else {
            dst[out++] = src[i];
        }
    }
    dst[out] = '\0';
    return out;
}

// Returns an allocated String (caller must destroy) or {NULL, 0} if not found
static inline String server_get_query_param(HttpRequest *req, const char *key) {
    if (!req || !key)
        return (String){NULL, 0};

    fio_str_info_s q = fio_http_query((fio_http_s *)req);
    if (!q.buf || q.len == 0)
        return (String){NULL, 0};

    size_t key_len = strlen(key);
    const char *p = q.buf;
    const char *end = q.buf + q.len;

    while (p < end) {
        const char *amp = memchr(p, '&', (size_t)(end - p));
        const char *pair_end = amp ? amp : end;
        const char *eq = memchr(p, '=', (size_t)(pair_end - p));

        size_t k_len = eq ? (size_t)(eq - p) : (size_t)(pair_end - p);
        if (k_len == key_len && memcmp(p, key, key_len) == 0) {
            if (!eq) {
                // Key exists with no value (e.g. "?flag")
                return string.new("");
            }
            const char *val_start = eq + 1;
            size_t val_len = (size_t)(pair_end - val_start);

            char *decoded = malloc(val_len + 1);
            if (!decoded)
                return (String){NULL, 0};

            size_t decoded_len = url_decode(decoded, val_start, val_len);
            String res = string.new(decoded); // or wrap directly depending on
                                              // cutil's String ownership
            free(decoded);
            return res;
        }

        p = amp ? amp + 1 : end;
    }

    return (String){NULL, 0};
}

const ServerNamespace Server = {
    .start = server_start,
    .periodicSchedular = server_schedule_periodic,
    .udsStart = uds_listen,
    .json = server_send_json,
    .text = server_send_text,
    .bytes = server_send_bytes,
    .static_bytes = server_send_static_bytes,
    .html = server_send_html,
    .query = server_get_query_param,
};

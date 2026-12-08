/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#define FIO_EXTERN
#define FIO_IO
#include "fio-stl.h"
#include "uds.h"
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

// Provided by server.c to share the existing background worker queue
extern void server_enqueue_async(void (*fn)(void *, void *), void *udata1,
                                 void *udata2);

static const uint8_t UDS_MAGIC[4] = {'Z', 'M', 'U', 0x01};
static UdsIngestHandler uds_handler = NULL;

typedef struct {
    uint8_t header_buf[sizeof(ZaimuUdsHeader)];
    size_t header_read;
    ZaimuUdsHeader header;
    bool header_parsed;
    uint8_t *payload_buf;
    size_t payload_read;
    bool handed_off;
} UdsConnState;

typedef struct {
    fio_io_s *io;
    ZaimuUdsHeader header;
    uint8_t *payload_buf;
} UdsWorkerJob;

static inline void uds_send_status_and_close(fio_io_s *io, UdsStatus status) {
    uint8_t code = (uint8_t)status;
    fio_io_write2(io, .buf = &code, .len = 1, .copy = 1);
    fio_io_close(io);
}

static void uds_worker_run(void *udata1, void *udata2) {
    (void)udata2;
    UdsWorkerJob *job = (UdsWorkerJob *)udata1;
    if (!job)
        return;

    UdsStatus status = UDS_STATUS_ERR;
    if (uds_handler) {
        status = uds_handler(job->header, job->payload_buf,
                             (size_t)job->header.payload_len);
    }

    uds_send_status_and_close(job->io, status);
    fio_io_free(job->io);
    free(job->payload_buf);
    free(job);
}

static void uds_on_attach(fio_io_s *io) {
    UdsConnState *state = calloc(1, sizeof(UdsConnState));
    if (!state) {
        fio_io_close(io);
        return;
    }
    fio_io_udata_set(io, state);
}

static void uds_on_data(fio_io_s *io) {
    UdsConnState *state = (UdsConnState *)fio_io_udata(io);
    if (!state || state->handed_off)
        return;

    // 1. Read fixed 64-byte header
    if (!state->header_parsed) {
        size_t need = sizeof(ZaimuUdsHeader) - state->header_read;
        ssize_t n =
            fio_io_read(io, state->header_buf + state->header_read, need);
        if (n <= 0)
            return;

        state->header_read += (size_t)n;
        if (state->header_read < sizeof(ZaimuUdsHeader))
            return;

        memcpy(&state->header, state->header_buf, sizeof(ZaimuUdsHeader));

        if (memcmp(state->header.magic, UDS_MAGIC, sizeof(UDS_MAGIC)) != 0 ||
            state->header.version != UDS_PROTOCOL_VERSION ||
            state->header.payload_len > UDS_MAX_PAYLOAD_SIZE) {
            uds_send_status_and_close(io, UDS_STATUS_ERR);
            return;
        }

        if (state->header.payload_len > 0) {
            state->payload_buf = malloc(state->header.payload_len);
            if (!state->payload_buf) {
                uds_send_status_and_close(io, UDS_STATUS_ERR);
                return;
            }
        }

        state->header_parsed = true;
    }

    // 2. Read raw .eml payload
    if (state->payload_read < state->header.payload_len) {
        size_t remaining = state->header.payload_len - state->payload_read;
        ssize_t n = fio_io_read(io, state->payload_buf + state->payload_read,
                                remaining);
        if (n <= 0)
            return;

        state->payload_read += (size_t)n;
        if (state->payload_read < state->header.payload_len)
            return;
    }

    // 3. Full payload received: hand off to worker queue
    UdsWorkerJob *job = malloc(sizeof(UdsWorkerJob));
    if (!job) {
        uds_send_status_and_close(io, UDS_STATUS_ERR);
        return;
    }

    job->io = fio_io_dup(io);
    job->header = state->header;
    job->payload_buf = state->payload_buf;

    // Transfer ownership of payload_buf to the worker job
    state->payload_buf = NULL;
    state->handed_off = true;

    server_enqueue_async(uds_worker_run, job, NULL);
}

static void uds_on_close(void *buf, void *udata) {
    (void)buf;
    UdsConnState *state = (UdsConnState *)udata;
    if (!state)
        return;

    if (!state->handed_off && state->payload_buf) {
        free(state->payload_buf);
    }
    free(state);
}

static fio_io_protocol_s uds_protocol = {
    .on_attach = uds_on_attach,
    .on_data = uds_on_data,
    .on_close = uds_on_close,
    .timeout = 10000, // 10s idle timeout for stalled clients
};

void uds_listen(const char *socket_path, UdsIngestHandler handler) {
    if (!socket_path || !handler)
        return;

    uds_handler = handler;
    unlink(socket_path);

    const size_t path_len = strlen(socket_path);
    char binding[path_len + 8]; // 7 for "unix://" + 1 for '\0'

    memcpy(binding, "unix://", 7);
    memcpy(binding + 7, socket_path, path_len + 1);

    fio_io_listen(binding, .protocol = &uds_protocol);
    chmod(socket_path, 0660);
}

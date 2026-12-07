/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef EMBEDDED_GLIBC_H_
#define EMBEDDED_GLIBC_H_

#define _GNU_SOURCE
// IWYU pragma: begin_exports
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>
// IWYU pragma: end_exports

static inline int zaimu_errno(void) { return errno; }

static inline void zaimu_set_errno(int err) { errno = err; }

#endif // EMBEDDED_GLIBC_H_

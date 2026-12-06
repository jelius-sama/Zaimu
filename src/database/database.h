/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef DATABASE_H_
#define DATABASE_H_

#include <sqlite3.h>

typedef struct {
    void (*open)(void);
    void (*close)(void);
    struct sqlite3 *conn;
} DatabaseNamespace;

extern DatabaseNamespace Database;

#endif // DATABASE_H_

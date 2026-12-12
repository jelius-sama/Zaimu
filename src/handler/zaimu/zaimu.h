/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef ZAIMU_HANDLER_H_
#define ZAIMU_HANDLER_H_

#include "cutil.h"

typedef struct {
    Result (*getMonths)(void *);
    Result (*getDashboardData)(void *);
    Result (*getTransactionData)(void *);
    Result (*postTransactionData)(void *);
    Result (*patchTransactionData)(void *);
    Result (*getPlanningData)(void *);
    Result (*putPlanningSettings)(void *);
    Result (*postPlanningPlans)(void *);
    Result (*putPlanningPlans)(void *);
    Result (*deletePlanningPlans)(void *);
    Result (*postPlanningGoals)(void *);
    Result (*putPlanningGoals)(void *);
    Result (*deletePlanningGoals)(void *);
    Result (*getFunds)(void *);
    Result (*postFunds)(void *);
    Result (*putFunds)(void *);
    Result (*deleteFunds)(void *);
    Result (*debitRecurringMandates)(void);
    Result (*getRecurringRules)(void *);
    Result (*getRecurringRule)(void *);
    Result (*postRecurringRules)(void *);
    Result (*patchRecurringRules)(void *);
    Result (*deleteRecurringRules)(void *);
} ZaimuHandlerNamespace;

#endif // ZAIMU_HANDLER_H_

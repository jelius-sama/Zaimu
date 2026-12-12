/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Handler

let ZaimuHandler = ZaimuHandlerNamespace(
    getMonths: api_months_get,
    getDashboardData: api_dashboard_get,
    getTransactionData: api_transactions_get,
    postTransactionData: api_transactions_post,
    patchTransactionData: api_transactions_patch,
    getPlanningData: api_planning_get,
    putPlanningSettings: api_planning_settings_put,
    postPlanningPlans: api_planning_plans_post,
    putPlanningPlans: api_planning_plans_put,
    deletePlanningPlans: api_planning_plans_delete,
    postPlanningGoals: api_planning_goals_post,
    putPlanningGoals: api_planning_goals_put,
    deletePlanningGoals: api_planning_goals_delete,
    getFunds: api_funds_get,
    postFunds: api_funds_post,
    putFunds: api_funds_put,
    deleteFunds: api_funds_delete,
    debitRecurringMandates: debit_recurring_mandates,
    getRecurringRules: api_recurring_get,
    getRecurringRule: api_recurring_get_one,
    postRecurringRules: api_recurring_post,
    patchRecurringRules: api_recurring_patch,
    deleteRecurringRules: api_recurring_delete,
)

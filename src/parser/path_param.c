/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#include "cutil.h"
#include "parser.h"
#include <stdbool.h>
#include <stddef.h>

const PathParamNamespace PathParam = {
    .create = path_param_create,
    .insert = path_param_insert,
    .destroy = path_param_destroy,
    .get = path_param_get,
};

static void destroy_string_stack(String *s) {
    if (!s) {
        return;
    }
    for (size_t i = 0; i < stack.len(s); i++) {
        string.destroy(&s[i]);
    }
    stack.free(s);
}

static bool is_param_segment(const String *seg) {
    return seg->len > 2 &&
           string.has_prefix(seg, "{",
                             CUTIL_STRF_CSTR | CUTIL_STRF_PRESERVE_SOURCE) &&
           string.has_suffix(seg, "}",
                             CUTIL_STRF_CSTR | CUTIL_STRF_PRESERVE_SOURCE);
}

Result parse_dynamic_path(const String dynamic_p, const String static_p) {
    String *dynamic_p_stack = NULL;
    String *static_p_stack = NULL;

    Result split_r = string.split(&dynamic_p, "/", CUTIL_STRF_CSTR);
    if (result.is_err(&split_r)) {
        return split_r;
    }
    dynamic_p_stack = result.unwrap_ptr(&split_r);
    result.destroy(&split_r);

    split_r = string.split(&static_p, "/", CUTIL_STRF_CSTR);
    if (result.is_err(&split_r)) {
        destroy_string_stack(dynamic_p_stack);
        return split_r;
    }
    static_p_stack = result.unwrap_ptr(&split_r);
    result.destroy(&split_r);

    size_t seg_count = stack.len(dynamic_p_stack);
    if (seg_count != stack.len(static_p_stack)) {
        goto mismatch;
    }

    // Pass 1: Verify all literal segments match before allocating anything.
    for (size_t i = 0; i < seg_count; i++) {
        if (!is_param_segment(&dynamic_p_stack[i]) &&
            !string.equals(&dynamic_p_stack[i], &static_p_stack[i])) {
            goto mismatch;
        }
    }

    // Pass 2: Route is guaranteed to match; extract {param} segments.
    void *path_param = PathParam.create();
    if (!path_param) {
        destroy_string_stack(dynamic_p_stack);
        destroy_string_stack(static_p_stack);
        return result.err("failed to allocate path params");
    }

    for (size_t i = 0; i < seg_count; i++) {
        if (is_param_segment(&dynamic_p_stack[i])) {
            String key = string.new("{");
            string.cut_prefix(&dynamic_p_stack[i], &key,
                              CUTIL_STRF_CONSUME | CUTIL_STRF_PRESERVE_SOURCE);
            string.cut_suffix(&key, "}", CUTIL_STRF_CSTR);

            String val = string.sprint("%S", static_p_stack[i]);
            PathParam.insert(path_param, key, val);
        }
    }

    destroy_string_stack(dynamic_p_stack);
    destroy_string_stack(static_p_stack);
    return result.ok_ptr(path_param);

mismatch:
    destroy_string_stack(dynamic_p_stack);
    destroy_string_stack(static_p_stack);
    return result.err("path pattern does not match");
}

/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

import Cutil
import Parser

@c private func matchWildcard(_ pattern: String, _ path: String) -> Bool {
    guard let p = pattern.data, let s = path.data else { return false }
    let pLen = Int(pattern.len)
    let sLen = Int(path.len)

    let slash: CChar = 0x2F  // '/'
    let asterisk: CChar = 0x2A  // '*'

    var pi = 0
    var si = 0

    // Backtrack state for single '*' (cannot cross '/')
    var singleP = -1
    var singleS = 0

    // Backtrack state for '**' (can cross '/')
    var doubleP = -1
    var doubleS = 0

    while si < sLen {
        if pi < pLen && p[pi] == asterisk {
            if pi + 1 < pLen && p[pi + 1] == asterisk {
                while pi < pLen && p[pi] == asterisk {
                    pi += 1
                }
                // "**/" can match zero segments (e.g. "/**/media/*.mkv" -> "/media/a.mkv")
                if pi < pLen && p[pi] == slash {
                    doubleP = pi  // Retry from '/' if zero-segment match fails
                    doubleS = si
                    pi += 1  // Try skipping "**/" first
                } else {
                    doubleP = pi
                    doubleS = si
                }
                singleP = -1
            } else {
                pi += 1
                singleP = pi
                singleS = si
            }
        } else if pi < pLen && p[pi] == s[si] {
            pi += 1
            si += 1
        } else if singleP != -1 && singleS < sLen && s[singleS] != slash {
            singleS += 1
            si = singleS
            pi = singleP
        } else if doubleP != -1 && doubleS <= sLen {
            si = doubleS
            doubleS += 1
            pi = doubleP
            singleP = -1
        } else {
            return false
        }
    }

    while pi < pLen && p[pi] == asterisk {
        pi += 1
    }

    return pi == pLen
}

let WildcardPathParser = WildcardPathParserNamespace(
    matchWildcard: matchWildcard
)

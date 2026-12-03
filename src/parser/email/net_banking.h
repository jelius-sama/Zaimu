/*
 * SPDX-License-Identifier: AGPL-3.0-or-later
 * Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>
 */

#ifndef NET_BANKING_PARSER_H_
#define NET_BANKING_PARSER_H_

#include "cutil.h"

/* Every field is an owned cutil String: whitespace-collapsed
 * Release the whole struct with `EmailParser.NetBanking.destroy()` */
typedef struct {
    String terminal_owner; // "AMAZON WEB SERVICES"
    String terminal_id;    // "89052009"
    String timestamp;      // "Dec 03, 2026, 12:10" (as written in the email)
    String transaction_number; // "180950"
    String amount;             // "732.46" (INR, kept as text on purpose)
    String transaction_type;   // "PURCHASE"
    String channel;            // "POS / ECOM"
    String message; // "The below transaction has been done using ..."
} TransactionAlert;

typedef struct {
    // raw: the full RFC 5322 message (headers + MIME body), e.g. a .eml file.
    // On success the Result holds a heap TransactionAlert* (result.unwrap_ptr).
    Result (*parse)(const String raw);
    void (*destroy)(TransactionAlert *alert);
} NetBankingEmailParserNamespace;

Result sbi_alert_parse(const String raw);
void sbi_alert_destroy(TransactionAlert *alert);

#define NET_BANKING_PARSER_INIT                                                \
    {.parse = sbi_alert_parse, .destroy = sbi_alert_destroy}

/*
 * Example: read an .eml file from disk and parse it.
 *
 * func readTextFile(at path: Swift.String) -> Optional<Swift.String> {
 *     guard let file = fopen(path, "r") else {
 *         return nil
 *     }
 *     defer { fclose(file) }
 *
 *     var result = ""
 *     let bufferSize = 1024
 *     let buffer = UnsafeMutablePointer<CChar>.allocate(capacity: bufferSize)
 *     defer { buffer.deallocate() }
 *
 *     // Read chunks until EOF
 *     while fgets(buffer, Int32(bufferSize), file) != nil {
 *         result += Swift.String(cString: buffer)
 *     }
 *
 *     return result
 * }
 *
 # @c public func main() -> Int {
 *     if let content = readTextFile(at: "\(Swift.String(cString: getenv("HOME")!))/message.eml") {
 *         var eml = string.new(content)
 *         var parse_res = EmailParser.NetBanking.parse(eml)
 *
 *         if !result.is_err(&parse_res) {
 *             // ok_ptr holds a heap TransactionAlert*; we own it until destroy().
 *             if let raw = result.unwrap_ptr(&parse_res) {
 *                 let alert = raw.assumingMemoryBound(to: TransactionAlert.self)
 *
 *                 string.print("Terminal owner:     %S\n", alert.pointee.terminal_owner)
 *                 string.print("Terminal id:        %S\n", alert.pointee.terminal_id)
 *                 string.print("Timestamp:          %S\n", alert.pointee.timestamp)
 *                 string.print("Transaction number: %S\n", alert.pointee.transaction_number)
 *                 string.print("Amount (INR):       %S\n", alert.pointee.amount)
 *                 string.print("Transaction type:   %S\n", alert.pointee.transaction_type)
 *                 string.print("Channel:            %S\n", alert.pointee.channel)
 *                 string.print("Message:            %S\n", alert.pointee.message)
 *
 *                 // To keep a value past destroy(), copy it out first:
 *                 // let amount = String.into(alert.pointee.amount)   // Swift.String
 *
 *                 EmailParser.NetBanking.destroy(alert)
 *             }
 *         } else {
 *             string.print("Failed to parse email: %S\n", parse_res.error)
 *         }
 *
 *         result.destroy(&parse_res)  // frees the error string; does nothing on success
 *         string.destroy(&eml)
 *     } else {
 *         logError("\(Swift.String(cString: getenv("HOME")!))/message.eml")
 *     }
 *
 *     return 0;
 * }
 *
 */

#endif // NET_BANKING_PARSER_H_

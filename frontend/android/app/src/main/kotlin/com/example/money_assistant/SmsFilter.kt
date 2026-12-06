package com.example.money_assistant

/**
 * Single source of truth (mirrors backend `is_transaction_message`) for deciding whether an
 * SMS may be notified about / forwarded to the app. Only completed debit/credit messages pass:
 * OTPs, promos, bill reminders, balance-only alerts and requests are dropped on-device.
 */
object SmsFilter {
    private val transactionalSender =
        Regex("^[A-Za-z0-9]{2,3}-[A-Za-z0-9]{2,16}-S$", RegexOption.IGNORE_CASE)
    private val sensitiveAuth =
        Regex("\\b(?:otp|one[\\s\\-]*time[\\s\\-]*password|password)\\b", RegexOption.IGNORE_CASE)
    private val money = Regex(
        "(?:INR|Rs\\.?|₹)\\s*[\\d,]+(?:\\.\\d{1,2})?|[\\d,]+(?:\\.\\d{1,2})?\\s*(?:INR|Rs\\.?|₹)",
        RegexOption.IGNORE_CASE
    )
    private val moneyMoved = Regex(
        "\\b(?:debited|credited|spent|paid|received|withdrawn|withdrawal|deducted|transferred|" +
            "sent|purchased?|refund(?:ed)?|deposited|reversed|reversal|payment of|txn of|transaction of)\\b",
        RegexOption.IGNORE_CASE
    )
    private val futureOrRequest = Regex(
        "(?:will be|to be|shall be|may be|would be|scheduled to be)\\s+(?:auto[\\s\\-]*)?(?:debited|credited|deducted|charged)" +
            "|requested\\s+(?:you\\s+)?(?:money|rs|inr|₹|payment)|collect\\s+request" +
            "|pay\\s+(?:now|before|by)|bill\\s+(?:is\\s+)?due|due\\s+(?:on|by|date)" +
            "|pre[\\s\\-]*approved|apply\\s+now|click\\s+(?:here|on|the)|limited\\s+(?:time|period)" +
            "|avail\\s+(?:now|offer)|upto\\s+(?:rs|inr|₹)|earn\\s+(?:rs|inr|₹)|win\\s+(?:rs|inr|₹)|reminder",
        RegexOption.IGNORE_CASE
    )
    private val strongDone = Regex(
        "\\b(?:debited|credited)\\b|\\b(?:spent|paid|received|withdrawn|sent)\\b",
        RegexOption.IGNORE_CASE
    )

    fun isTransactionMessage(text: String): Boolean {
        if (sensitiveAuth.containsMatchIn(text)) return false
        if (!money.containsMatchIn(text)) return false
        if (!moneyMoved.containsMatchIn(text)) return false
        if (futureOrRequest.containsMatchIn(text)) {
            val remaining = futureOrRequest.replace(text, " ")
            if (!strongDone.containsMatchIn(remaining)) return false
        }
        return true
    }

    /** True if this SMS should be notified about / forwarded to Flutter. */
    fun isAllowed(sender: String, body: String): Boolean {
        val cleanSender = sender.trim()
        if (!transactionalSender.matches(cleanSender)) return false
        if (sensitiveAuth.containsMatchIn(cleanSender)) return false
        return isTransactionMessage(body)
    }
}

package com.microastra.foundation

import java.math.BigDecimal
import java.math.MathContext
import java.text.DateFormat
import java.util.Date
import java.util.Locale

/**
 * Readable instrument values: display zoom to one decimal, exposure in a sensible unit with at most three
 * significant figures, and plain dates and sizes instead of raw epoch milliseconds and byte counts.
 * Pure Kotlin so it is unit-tested on the JVM; mirrors InstrumentFormat in ios/Sources/InstrumentUI.swift.
 */
object InstrumentFormat {
    fun zoom(value: Float): String = String.format(Locale.ROOT, "%.1f×", value)
    fun percent(value: Float): String = "${Math.round(value * 100f)}%"
    fun iso(value: Double): String = "ISO ${Math.round(value)}"
    fun significant(value: Double, digits: Int = 3): String =
        if (value == 0.0 || !value.isFinite()) "0"
        else BigDecimal(value).round(MathContext(digits)).stripTrailingZeros().toPlainString()
    fun exposure(ns: Double): String = when {
        ns >= 1e9 -> "${significant(ns / 1e9)} s"
        ns >= 1e6 -> "${significant(ns / 1e6)} ms"
        ns >= 1e3 -> "${significant(ns / 1e3)} µs"
        else -> "${significant(ns)} ns"
    }
    /** Decimal (1000-based) file size, like the iOS file-size formatter. */
    fun bytes(count: Long): String = when {
        count < 1000 -> "$count bytes"
        count < 1_000_000 -> "${significantOne(count / 1e3)} KB"
        count < 1_000_000_000 -> "${significantOne(count / 1e6)} MB"
        else -> "${significantOne(count / 1e9)} GB"
    }
    private fun significantOne(v: Double): String =
        if (v >= 100) Math.round(v).toString() else String.format(Locale.ROOT, "%.1f", v).removeSuffix(".0")
    fun date(millis: Long, locale: Locale = Locale.getDefault()): String =
        DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT, locale).format(Date(millis))
}

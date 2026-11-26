package com.joytech.hexcy

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.io.IOException
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.concurrent.TimeUnit

/**
 * KBZPay precreate for the PG web checkout (ported from PGInAppSDK 1.x, UAT only).
 * Mirrors PGKBZPay in ios/Runner/AppDelegate.swift.
 */
internal object PgKbzPay {
    const val UAT_GATEWAY_ORIGIN = "https://paymentaggregatoruat.kbzbank.com"

    // Values supplied by the PG aggregator's PGInAppSDK (UAT).
    private const val APP_ID = "kpe1107bc526d403dd7431c794a3eb80"
    private const val MERCHANT_CODE = "70477201"
    private const val SIGN_KEY = "acedatasystem@123"
    private const val PRECREATE_URL = "http://api-uat.kbzpay.com/payment/gateway/uat/precreate"

    private val random = SecureRandom()
    private val client = OkHttpClient.Builder()
        .connectTimeout(30, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .build()

    private fun nonce(): String = java.lang.Long.toUnsignedString(random.nextLong() or 1L)
    private fun timestamp(): String = (System.currentTimeMillis() / 1000).toString()

    /** SHA256(sorted non-empty "k=v&" pairs + "key=<signKey>"), uppercase hex. */
    private fun sign(fields: Map<String, String>): String {
        val base = fields
            .filter { it.key != "sign" && it.key != "sign_type" && it.value.isNotEmpty() }
            .toSortedMap()
            .entries
            .joinToString("") { "${it.key}=${it.value}&" } + "key=$SIGN_KEY"
        return MessageDigest.getInstance("SHA-256")
            .digest(base.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02X".format(it) }
    }

    /** Returns the prepay_id, or throws with a user-facing message. Call off the main thread. */
    fun precreate(merchantOrderId: String, amount: String, notifyBase: String): String {
        val nonceStr = nonce()
        val time = timestamp()
        val notifyUrl = "$notifyBase/payment/notify"
        val biz = mapOf(
            "appid" to APP_ID,
            "callback_info" to "callbackinfo_test",
            "merch_code" to MERCHANT_CODE,
            "merch_order_id" to merchantOrderId,
            "timeout_express" to "100m",
            "title" to "Payment From Android App",
            "total_amount" to amount,
            "trade_type" to "APP",
            "trans_currency" to "MMK",
        )
        val signFields = biz + mapOf(
            "method" to "kbz.payment.precreate",
            "nonce_str" to nonceStr,
            "notify_url" to notifyUrl,
            "timestamp" to time,
            "version" to "1.0",
        )
        val body = JSONObject().put(
            "Request",
            JSONObject()
                .put("biz_content", JSONObject(biz))
                .put("method", "kbz.payment.precreate")
                .put("nonce_str", nonceStr)
                .put("notify_url", notifyUrl)
                .put("sign", sign(signFields))
                .put("sign_type", "SHA256")
                .put("timestamp", time)
                .put("version", "1.0"),
        ).toString().toRequestBody("application/json".toMediaType())

        val text = try {
            client.newCall(Request.Builder().url(PRECREATE_URL).post(body).build())
                .execute()
                .use { it.body?.string().orEmpty() }
        } catch (_: IOException) {
            throw IllegalStateException("Cannot connect to KBZPay. Please check your internet connection.")
        }
        val response = runCatching { JSONObject(text).getJSONObject("Response") }.getOrNull()
            ?: throw IllegalStateException("Invalid response from KBZPay. Please try again.")
        val ok = response.optString("result") == "SUCCESS" || response.optString("code") == "0"
        val prepayId = response.optString("prepay_id")
        if (ok && prepayId.isNotEmpty()) return prepayId
        val msg = response.optString("msg").ifEmpty { response.optString("code").ifEmpty { "Unknown error" } }
        throw IllegalStateException("KBZPay error: $msg")
    }

    /** orderInfo and sign for KBZPay.startPay. */
    fun launchArguments(prepayId: String): Pair<String, String> {
        val nonceStr = nonce()
        val time = timestamp()
        val fields = mapOf(
            "appid" to APP_ID,
            "merch_code" to MERCHANT_CODE,
            "nonce_str" to nonceStr,
            "prepay_id" to prepayId,
            "timestamp" to time,
        )
        val orderInfo =
            "appid=$APP_ID&merch_code=$MERCHANT_CODE&nonce_str=$nonceStr&prepay_id=$prepayId&timestamp=$time"
        return orderInfo to sign(fields)
    }
}

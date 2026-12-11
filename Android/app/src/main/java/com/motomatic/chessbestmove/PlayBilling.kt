package com.motomatic.chessbestmove

import android.app.Activity
import android.content.Context
import android.util.Base64
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.android.billingclient.api.AcknowledgePurchaseParams
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.BillingClient.ProductType
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import com.android.billingclient.api.acknowledgePurchase
import com.android.billingclient.api.queryProductDetails
import com.android.billingclient.api.queryPurchasesAsync
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import java.security.KeyFactory
import java.security.Signature
import java.security.spec.X509EncodedKeySpec
import kotlin.coroutines.resume

internal enum class ProPlan(val nameRes: Int, val detailRes: Int) {
    Lifetime(R.string.pro_lifetime, R.string.pro_lifetime_detail),
    Yearly(R.string.pro_yearly, R.string.pro_yearly_detail),
    Weekly(R.string.pro_weekly, R.string.pro_weekly_detail),
}

internal data class PlayOffer(
    val plan: ProPlan,
    val product: ProductDetails,
    val token: String?,
    val price: String,
    val trial: Boolean = false,
)

internal class PlayBilling(context: Context, private val scope: CoroutineScope) {
    private val preferences = context.getSharedPreferences("play-purchases", Context.MODE_PRIVATE)
    private val publicKey = runCatching {
        val signingKey = context.resources.openRawResource(R.raw.play_licensing_key).use { it.readBytes() }
        KeyFactory.getInstance("RSA").generatePublic(X509EncodedKeySpec(Base64.decode(signingKey, Base64.DEFAULT)))
    }.getOrNull()
    private val verification = Mutex()
    private var refreshJob: Job? = null

    var lifetime by mutableStateOf(readLifetime())
        private set
    var subscribed by mutableStateOf(false)
        private set
    val hasPro: Boolean get() = lifetime || subscribed
    var offers by mutableStateOf<List<PlayOffer>>(emptyList())
        private set
    var busy by mutableStateOf(false)
        private set
    var message by mutableStateOf<Int?>(null)
        private set

    private val client = BillingClient.newBuilder(context.applicationContext)
        .enableAutoServiceReconnection()
        .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
        .setListener { result, purchases ->
            scope.launch {
                busy = false
                when (result.responseCode) {
                    BillingResponseCode.OK -> verification.withLock {
                        val active = purchases.orEmpty().filter(::verify)
                        active.forEach { grant(it); acknowledge(it) }
                        message = when {
                            active.isNotEmpty() -> R.string.pro_restored
                            purchases.orEmpty().any { it.purchaseState == Purchase.PurchaseState.PENDING } -> R.string.pro_pending
                            else -> R.string.pro_purchase_error
                        }
                    }
                    BillingResponseCode.USER_CANCELED -> Unit
                    BillingResponseCode.ITEM_ALREADY_OWNED -> refresh(restore = true)
                    else -> message = R.string.pro_purchase_error
                }
            }
        }.build()

    fun refresh(catalog: Boolean = false, restore: Boolean = false) {
        val previous = refreshJob
        if (previous?.isActive == true && !catalog && !restore) return
        refreshJob = scope.launch {
            previous?.join()
            if (catalog || restore) {
                busy = true
                message = null
            }
            try {
                val available = withTimeoutOrNull(8_000) {
                    verification.withLock {
                        if (!connect()) return@withLock false
                        val lifetimeChecked = inventory(ProductType.INAPP, LIFETIME_ID)
                        val subscriptionChecked = inventory(ProductType.SUBS, PRO_ID)
                        if (catalog) queryCatalog()
                        lifetimeChecked && subscriptionChecked
                    }
                } == true
                if (restore) message = when {
                    hasPro -> R.string.pro_restored
                    available -> R.string.pro_nothing_to_restore
                    else -> R.string.pro_unavailable
                }
                if (catalog && offers.isEmpty() && message == null) message = R.string.pro_unavailable
            } finally {
                if (catalog || restore) busy = false
            }
        }
    }

    /** Give Play a chance to restore purchases before using a free analysis on launch. */
    suspend fun awaitInitialAccess() {
        if (!hasPro) withTimeoutOrNull(2_500) { refreshJob?.join() }
    }

    fun buy(activity: Activity, offer: PlayOffer) {
        if (busy) return
        message = null
        if (publicKey == null || !client.isReady) {
            refresh(catalog = true)
            return
        }
        val product = BillingFlowParams.ProductDetailsParams.newBuilder()
            .setProductDetails(offer.product).apply { offer.token?.let(::setOfferToken) }.build()
        val result = client.launchBillingFlow(activity, BillingFlowParams.newBuilder()
            .setProductDetailsParamsList(listOf(product)).build())
        when (result.responseCode) {
            BillingResponseCode.OK -> busy = true
            BillingResponseCode.ITEM_ALREADY_OWNED -> refresh(restore = true)
            else -> message = R.string.pro_purchase_error
        }
    }

    fun close() {
        client.endConnection()
    }

    private suspend fun connect(): Boolean {
        if (publicKey == null) return false
        if (client.isReady) return true
        return suspendCancellableCoroutine { continuation ->
            client.startConnection(object : BillingClientStateListener {
                override fun onBillingSetupFinished(result: BillingResult) {
                    if (continuation.isActive) continuation.resume(result.responseCode == BillingResponseCode.OK)
                }

                override fun onBillingServiceDisconnected() {
                    if (continuation.isActive) continuation.resume(false)
                }
            })
        }
    }

    private suspend fun inventory(type: String, productId: String): Boolean {
        val result = client.queryPurchasesAsync(QueryPurchasesParams.newBuilder().setProductType(type).build())
        if (result.billingResult.responseCode != BillingResponseCode.OK) return false
        val active = result.purchasesList.filter { productId in it.products && verify(it) }
        if (type == ProductType.INAPP) saveLifetime(active.firstOrNull()) else subscribed = active.isNotEmpty()
        active.forEach { acknowledge(it) }
        return true
    }

    private suspend fun queryCatalog() {
        fun request(id: String, type: String) = QueryProductDetailsParams.Product.newBuilder()
            .setProductId(id).setProductType(type).build()
        // Product queries must use a single Google Play product type per request.
        suspend fun query(id: String, type: String): ProductDetails? {
            val result = client.queryProductDetails(QueryProductDetailsParams.newBuilder()
                .setProductList(listOf(request(id, type))).build())
            return result.productDetailsList?.firstOrNull { it.productId == id }
        }
        val oneTime = query(LIFETIME_ID, ProductType.INAPP)
        val lifetimeOption = oneTime?.oneTimePurchaseOfferDetailsList?.firstOrNull {
            it.purchaseOptionId == "buy" && it.offerId == null
        } ?: oneTime?.oneTimePurchaseOfferDetails?.takeIf { it.purchaseOptionId == null && it.offerId == null }
        val subscription = query(PRO_ID, ProductType.SUBS)
        offers = listOfNotNull(
            if (oneTime != null && lifetimeOption != null) PlayOffer(ProPlan.Lifetime, oneTime,
                lifetimeOption.offerToken, lifetimeOption.formattedPrice) else null,
            subscription?.let { plan(it, ProPlan.Yearly, "yearly", "P1Y") },
            subscription?.let { plan(it, ProPlan.Weekly, "weekly", "P1W") },
        )
    }

    private fun plan(product: ProductDetails, plan: ProPlan, baseId: String, period: String): PlayOffer? {
        val options = product.subscriptionOfferDetails.orEmpty().filter { it.basePlanId == baseId }
        val trial = options.firstOrNull {
            val phases = it.pricingPhases.pricingPhaseList
            if (it.offerId != "trial-7d" || phases.size != 2) return@firstOrNull false
            val free = phases.first()
            free.priceAmountMicros == 0L && free.billingPeriod in setOf("P7D", "P1W") && when (free.recurrenceMode) {
                ProductDetails.RecurrenceMode.NON_RECURRING -> true
                ProductDetails.RecurrenceMode.FINITE_RECURRING -> free.billingCycleCount == 1
                else -> false
            }
        }
        val selected = trial ?: options.firstOrNull { it.offerId == null } ?: return null
        val billed = selected.pricingPhases.pricingPhaseList.lastOrNull() ?: return null
        if (billed.billingPeriod != period || billed.recurrenceMode != ProductDetails.RecurrenceMode.INFINITE_RECURRING) return null
        return PlayOffer(plan, product, selected.offerToken, billed.formattedPrice, trial != null)
    }

    private fun grant(purchase: Purchase) {
        if (LIFETIME_ID in purchase.products) saveLifetime(purchase)
        if (PRO_ID in purchase.products) subscribed = true
    }

    private suspend fun acknowledge(purchase: Purchase) {
        if (purchase.isAcknowledged) return
        client.acknowledgePurchase(AcknowledgePurchaseParams.newBuilder()
            .setPurchaseToken(purchase.purchaseToken).build())
    }

    private fun saveLifetime(purchase: Purchase?) {
        lifetime = purchase != null
        preferences.edit().putString("receipt", purchase?.originalJson)
            .putString("signature", purchase?.signature).apply()
    }

    private fun readLifetime(): Boolean = runCatching {
        val json = preferences.getString("receipt", null) ?: return false
        val signature = preferences.getString("signature", null) ?: return false
        val purchase = Purchase(json, signature)
        LIFETIME_ID in purchase.products && verify(purchase)
    }.getOrDefault(false)

    private fun verify(purchase: Purchase): Boolean {
        if (purchase.purchaseState != Purchase.PurchaseState.PURCHASED || purchase.isSuspended ||
            purchase.packageName != BuildConfig.APPLICATION_ID || purchase.products.none { it == PRO_ID || it == LIFETIME_ID }) return false
        val key = publicKey ?: return false
        return runCatching {
            val verifier = Signature.getInstance("SHA1withRSA")
            verifier.initVerify(key)
            verifier.update(purchase.originalJson.encodeToByteArray())
            verifier.verify(Base64.decode(purchase.signature, Base64.DEFAULT))
        }.getOrDefault(false)
    }

    companion object {
        const val LIFETIME_ID = "pro_lifetime"
        const val PRO_ID = "pro"
    }
}

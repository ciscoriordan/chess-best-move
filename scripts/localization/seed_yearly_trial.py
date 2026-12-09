#!/usr/bin/env python3
"""Add reviewed copy for the seven-day Pro Yearly introductory offer."""
import app

KEYS = (
    "7 days free, then %@/year",
    "Start Free Trial",
    "After 7 days, your Apple Account is charged %@ per year unless you cancel at least 24 hours before the trial ends. Manage or cancel in Settings > Apple Account > Subscriptions.",
)
COPY = {
    "es": (
        "7 días gratis, después %@ al año", "Iniciar prueba gratuita",
        "Tras 7 días se cobrarán %@ al año en tu cuenta de Apple, salvo que canceles al menos 24 horas antes de que termine la prueba. Gestiona o cancela la suscripción en Ajustes > Cuenta de Apple > Suscripciones.",
    ),
    "es-419": (
        "7 días gratis, luego %@ al año", "Iniciar prueba gratis",
        "Después de 7 días se cobrarán %@ al año a tu cuenta de Apple, a menos que canceles al menos 24 horas antes de que termine la prueba. Administra o cancela la suscripción en Configuración > Cuenta de Apple > Suscripciones.",
    ),
    "pt-BR": (
        "7 dias grátis, depois %@ por ano", "Iniciar teste grátis",
        "Após 7 dias, sua Conta Apple será cobrada em %@ por ano, a menos que você cancele pelo menos 24 horas antes do fim do teste. Gerencie ou cancele em Ajustes > Conta Apple > Assinaturas.",
    ),
    "fr": (
        "7 jours gratuits, puis %@ par an", "Commencer l’essai gratuit",
        "Après 7 jours, %@ par an seront débités de votre compte Apple, sauf si vous résiliez au moins 24 heures avant la fin de l’essai. Gérez ou résiliez l’abonnement dans Réglages > Compte Apple > Abonnements.",
    ),
    "de": (
        "7 Tage kostenlos, danach %@ pro Jahr", "Kostenlos testen",
        "Nach 7 Tagen wird dein Apple Account mit %@ pro Jahr belastet, wenn du nicht mindestens 24 Stunden vor Ablauf des Testzeitraums kündigst. Verwalte oder kündige das Abo unter Einstellungen > Apple Account > Abonnements.",
    ),
    "it": (
        "7 giorni gratis, poi %@ all’anno", "Inizia la prova gratuita",
        "Dopo 7 giorni il tuo Apple Account riceverà un addebito di %@ all’anno, salvo disdetta almeno 24 ore prima della fine della prova. Gestisci o annulla l’abbonamento in Impostazioni > Apple Account > Abbonamenti.",
    ),
    "tr": (
        "7 gün ücretsiz, ardından yılda %@", "Ücretsiz Denemeyi Başlat",
        "Deneme sona ermeden en az 24 saat önce iptal etmezsen 7 günün ardından Apple Hesabından yıllık %@ alınır. Aboneliği Ayarlar > Apple Hesabı > Abonelikler bölümünden yönetebilir veya iptal edebilirsin.",
    ),
    "hi": (
        "7 दिन मुफ़्त, फिर %@ प्रति वर्ष", "मुफ़्त ट्रायल शुरू करें",
        "अगर आप ट्रायल खत्म होने से कम से कम 24 घंटे पहले रद्द नहीं करते, तो 7 दिन बाद आपके Apple खाते से प्रति वर्ष %@ लिया जाएगा। प्रबंधित या रद्द करने के लिए सेटिंग्ज़ > Apple खाता > सदस्यताएँ खोलें।",
    ),
    "fil": (
        "7 araw na libre, pagkatapos ay %@ kada taon", "Simulan ang Libreng Pagsubok",
        "Pagkatapos ng 7 araw, sisingilin ang Apple Account mo ng %@ kada taon maliban kung magkakansela ka nang hindi bababa sa 24 na oras bago matapos ang pagsubok. Pamahalaan o kanselahin sa Settings > Apple Account > Subscriptions.",
    ),
    "pl": (
        "7 dni bez opłat, potem %@ rocznie", "Rozpocznij bezpłatny okres próbny",
        "Po 7 dniach z konta Apple zostanie pobrana opłata %@ rocznie, chyba że anulujesz subskrypcję co najmniej 24 godziny przed końcem okresu próbnego. Subskrypcją możesz zarządzać w Ustawienia > Konto Apple > Subskrypcje.",
    ),
    "nl": (
        "7 dagen gratis, daarna %@ per jaar", "Start de gratis proefperiode",
        "Na 7 dagen wordt je Apple Account belast met %@ per jaar, tenzij je minstens 24 uur vóór het einde van de proefperiode opzegt. Beheer of beëindig het abonnement via Instellingen > Apple Account > Abonnementen.",
    ),
}


def main():
    catalog_path = app.CATALOGS["Localizable"]
    catalog = app.read(catalog_path)
    for key in KEYS:
        catalog["strings"].setdefault(key, {"extractionState": "manual"})
    app.write(catalog_path, catalog)
    source = app.extract()
    ids = [app.identity("Localizable", key) for key in KEYS]
    assert set(COPY) == set(app.TARGETS)
    reviews = app.DATA / "reviewed"
    for locale, translations in COPY.items():
        file = reviews / f"{locale}.json"
        records = app.read(file)
        for key, translation in zip(ids, translations, strict=True):
            original = source[key]["source"]
            assert app.signature(translation) == app.signature(original), locale
            entry = {
                "source": original,
                "translation": translation,
                "origin": "editorial",
                "reason": "Disclose the eligible yearly introductory offer and annual renewal price.",
                "reviewedAt": "2026-12-09T00:00:00Z",
            }
            if locale == "es-419":
                entry["baseLocale"] = "es"
                entry["baseReviewSHA256"] = app.review_fingerprint(app.read(reviews / "es.json")[key])
            records[key] = entry
        app.write(file, records)
    app.build(source)


if __name__ == "__main__":
    main()

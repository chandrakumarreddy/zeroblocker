enum TrustedService {
    static let hosts = captchas + payments

    private static let captchas = [
        "arkoselabs.com",
        "awswaf.com",
        "captcha-delivery.com",
        "challenges.cloudflare.com",
        "datadome.co",
        "friendlycaptcha.com",
        "friendlycaptcha.eu",
        "funcaptcha.com",
        "geetest.com",
        "geevisit.com",
        "hcaptcha.com",
        "mtcaptcha.com",
        "perimeterx.net",
        "px-captcha.com",
        "px-cdn.net",
        "px-client.net",
        "px-cloud.net",
        "recaptcha.google.com",
        "recaptcha.net",
        "smartcaptcha.yandexcloud.net",
    ]

    private static let payments = [
        "adyen.com",
        "api.braintreegateway.com",
        "api.razorpay.com",
        "api.sandbox.braintreegateway.com",
        "assets.braintreegateway.com",
        "braintree-api.com",
        "c.paypal.com",
        "cardinalcommerce.com",
        "cashfree.com",
        "ccavenue.com",
        "cdn.razorpay.com",
        "checkout.com",
        "checkout.razorpay.com",
        "js.braintreegateway.com",
        "kaptcha.com",
        "klarna.com",
        "klarnacdn.net",
        "link.com",
        "mercadopago.com",
        "mlstatic.com",
        "online-metrix.net",
        "paypalobjects.com",
        "payu.in",
        "phonepe.com",
        "securegw.paytm.in",
        "squarecdn.com",
        "squareup.com",
        "stripe.com",
        "stripe.network",
        "www.paypal.com",
        "www.sandbox.paypal.com",
    ]

    static let rules: [SafariRule] = (
        hosts.map(RuleBuilder.hostFilter)
            + ["google.com", "gstatic.com"].map { "^https://([^:/]+\\.)?\(RuleBuilder.escaped($0))/recaptcha/" }
    ).map {
        SafariRule(trigger: .init(urlFilter: $0), action: .init(type: "ignore-previous-rules"))
    }

    static func includes(_ host: String) -> Bool {
        hosts.contains { Domain.host(host, isWithin: $0) }
    }
}

import HasalaDesign
import HasalaModels
import SwiftUI

extension CloudConsentContent {
  static let sortTheRest = CloudConsentContent(
    id: "sort",
    title: "Sort the rest with Cloudflare AI?",
    lead: "Hasala's merchant list and your last picks sort what they can. For the rest, Hasala can ask Cloudflare's AI, one merchant name per request. Off unless you turn it on.",
    points: [
      (.tag, "Only the merchant name",
       "From the alert, like \u{201C}CAFE EXAMPLE JBR\u{201D} (sent in lower case), with Hasala's built-in categories and the app version. Each name is asked about once."),
      (.eyeSlash, "What's not sent",
       "The amount, date, card, bank, your own category names, your name or your account."),
      (.cloud, "What Cloudflare sees", CloudConsentContent.cloudflareSees),
      (.done, "Filed only when it's very sure",
       "Marked \u{201C}Sorted by Cloudflare AI\u{201D} and counted at once. The rest wait in Review."),
      (.check, "Yours to change",
       "Turns on Merchant suggestions and Sort automatically on this iPhone. Turn either off in Profile \u{203A} Cloud suggestions."),
    ])
}

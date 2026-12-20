// Fold cases for the three investment kinds: holding_set, holding_event and broker_statement.
// All synthetic: fictional companies, no account identifier of any kind.
enum InvestmentGoldens {
  typealias G = FoldGoldens

  static func op(_ n: Int, _ type: String, _ payload: String, at: String = "2026-10-09T08:00:00.000Z") -> String {
    G.op(type, payload, id: "op-inv-\(n)", at: at)
  }

  static func listed(_ n: Int, name: String = "Example Holdings", active: Bool = true, at: String = "2026-10-09T08:00:00.000Z") -> String {
    op(
      n, "holding_set",
      #"{"id":"hd_listed","name":"\#(name)","kind":"listed","currency":"AED","place":"Broker app","symbol":"EXMPL","market":"DFM","instrument":"shares","cap_minor":null,"discount_bp":null,"note":null,"active":\#(active)}"#,
      at: at)
  }

  static func safe(_ n: Int) -> String {
    op(
      n, "holding_set",
      #"{"id":"hd_safe","name":"Qamar Labs","kind":"startup","currency":"USD","place":null,"symbol":null,"market":null,"instrument":"safe","cap_minor":"800000000","discount_bp":2000,"note":"Signed with the founders","active":true}"#
    )
  }

  static func event(_ n: Int, _ id: String, _ holding: String, _ kind: String, on: String = "2026-10-09", _ rest: String = "") -> String {
    op(n, "holding_event", #"{"id":"\#(id)","holding":"\#(holding)","on":"\#(on)","kind":"\#(kind)"\#(rest),"void":false}"#)
  }

  static let position =
    #"{"k":"100001","s":"EXMPL","n":"Example Holdings","m":"NASDAQ","a":"stock","c":"USD","u":"45000000","p":"168000000","b":"544500"}"#
  static let short = #"{"k":"SMPL B.ARCA","s":"SMPL B","n":"Sample Fund","a":"fund","c":"USD","u":"-9000000","p":"604000000","b":"-493200"}"#

  static func statement(
    _ n: Int, _ id: String, connection: String = "bc_1", asOf: String, positions: [String] = [position], cash: String = #"[{"c":"AED","m":"108664"}]"#,
    _ rest: String = "", at: String = "2026-10-09T08:00:00.000Z"
  ) -> String {
    op(
      n, "broker_statement",
      #"{"id":"\#(id)","connection":"\#(connection)","broker":"ibkr","label":"Interactive Brokers","as_of":"\#(asOf)","base":"USD","positions":[\#(positions.joined(separator: ","))],"cash":\#(cash)\#(rest)}"#,
      at: at)
  }

  static let set = FoldGoldenSet(
    file: "fold-v4-investments.json",
    note:
      "The three investment kinds, added at schema 4 with no bump: holding_set and holding_event (keyed by id, last in log order wins) and broker_statement (one statement kept per connection: a removal, which is final, or else the live statement with the greatest as_of, then the later position). Each travels in a blob of its own. holding_event.on is the one date in the log that may predate 2000: 1900-01-01 to 2099-12-31. A position key is 1-40 bytes of printable ASCII; no key, symbol or market has a space at either end; no two positions share a key and no two cash rows a currency, byte for byte. *_minor is hundredths of the currency; *_micro is millionths of a unit or of one major currency unit, as a decimal-integer string. The witness sections holdings, holding_events and broker_statements are written only when they hold something.",
    cases: [
      FoldGoldenCase(
        name: "holding-last-write-wins",
        note:
          "The last holding_set for an id wins whole, whatever its stamp or its writer, and the holding keeps the seq it first had. active:false takes it out of the totals and keeps its events.",
        blobs: [
          (1, G.w1, [listed(1)]), (2, G.w1, [safe(2)]),
          (3, G.w1, [event(3, "he_1", "hd_listed", "buy", #","units_micro":"1200000000","amount_minor":"1224000""#)]),
          (4, G.w2, [listed(4, name: "Example Holdings PJSC", active: false, at: "2026-01-01T00:00:00.000Z")]),
        ]),
      FoldGoldenCase(
        name: "holding-shapes",
        note:
          "A symbol and a market are only for a listed holding; a cap and a discount only for a safe or a note. An op that breaks a rule is invalid_payload and installs nothing; absent and null optional keys read the same.",
        blobs: [
          (1, G.w1, [op(1, "holding_set", #"{"id":"hd_bare","name":"Lumen Data","kind":"private","currency":"USD","active":true}"#)]),
          (2, G.w1, [op(2, "holding_set", #"{"id":"hd_note","name":"Qamar Labs","kind":"startup","currency":"USD","instrument":"note","discount_bp":0,"active":true}"#)]),
          (3, G.w1, [op(3, "holding_set", #"{"id":"hd_cash","name":"Cash at the broker","kind":"cash","currency":"AED","place":"Broker app","active":true}"#)]),
          (4, G.w1, [op(4, "holding_set", #"{"id":"hd_x1","name":"Symbol on a startup","kind":"startup","currency":"USD","symbol":"QMR","active":true}"#)]),
          (5, G.w1, [op(5, "holding_set", #"{"id":"hd_x2","name":"Market on a private company","kind":"private","currency":"USD","market":"DFM","active":true}"#)]),
          (6, G.w1, [op(6, "holding_set", #"{"id":"hd_x3","name":"Cap on shares","kind":"private","currency":"USD","instrument":"shares","cap_minor":"800000000","active":true}"#)]),
          (7, G.w1, [op(7, "holding_set", #"{"id":"hd_x4","name":"Discount with no instrument","kind":"startup","currency":"USD","discount_bp":2000,"active":true}"#)]),
          (8, G.w1, [op(8, "holding_set", #"{"id":"hd_x5","name":"Discount over the top","kind":"startup","currency":"USD","instrument":"safe","discount_bp":10001,"active":true}"#)]),
          (9, G.w1, [op(9, "holding_set", #"{"id":"hd_x6","name":"Symbol in small letters","kind":"listed","currency":"AED","symbol":"exmpl","active":true}"#)]),
          (10, G.w1, [op(10, "holding_set", #"{"id":"hd_x7","name":"No active","kind":"other","currency":"AED"}"#)]),
          (11, G.w1, [op(11, "holding_set", #"{"id":"hd_x8","name":"Empty note","kind":"other","currency":"AED","note":"","active":true}"#)]),
        ]),
      FoldGoldenCase(
        name: "holding-events-by-kind",
        note:
          "What each kind carries: buy and sell an amount and maybe units; mark exactly one of a price and a value; convert units and maybe a price; payout an amount; writeoff nothing. Anything else is invalid_payload.",
        blobs: [
          (1, G.w1, [listed(1)]), (2, G.w1, [safe(2)]),
          (3, G.w1, [event(3, "he_buy", "hd_listed", "buy", on: "2026-01-05", #","units_micro":"1200000000","amount_minor":"1224000""#)]),
          (4, G.w1, [event(4, "he_buy2", "hd_safe", "buy", on: "2025-03-14", #","amount_minor":"1000000","note":"Wire sent""#)]),
          (5, G.w1, [event(5, "he_sell", "hd_listed", "sell", #","units_micro":"200000000","amount_minor":"270000""#)]),
          (6, G.w1, [event(6, "he_sell2", "hd_listed", "sell", #","amount_minor":"0""#)]),
          (7, G.w1, [event(7, "he_price", "hd_listed", "mark", #","price_micro":"13450000""#)]),
          (8, G.w1, [event(8, "he_value", "hd_safe", "mark", on: "2026-03-14", #","value_minor":"1000000""#)]),
          (9, G.w1, [event(9, "he_conv", "hd_safe", "convert", on: "2026-06-01", #","units_micro":"5000000000","price_micro":"2000000""#)]),
          (10, G.w1, [event(10, "he_conv2", "hd_safe", "convert", on: "2026-06-02", #","units_micro":"5000000000""#)]),
          (11, G.w1, [event(11, "he_pay", "hd_safe", "payout", on: "2026-09-01", #","amount_minor":"1500000""#)]),
          (12, G.w1, [event(12, "he_off", "hd_listed", "writeoff", on: "2026-10-10")]),
          (13, G.w1, [event(13, "he_x1", "hd_listed", "buy")]),
          (14, G.w1, [event(14, "he_x2", "hd_listed", "buy", #","units_micro":"0","amount_minor":"100""#)]),
          (15, G.w1, [event(15, "he_x3", "hd_listed", "mark", #","price_micro":"13450000","value_minor":"1614000""#)]),
          (16, G.w1, [event(16, "he_x4", "hd_listed", "mark")]),
          (17, G.w1, [event(17, "he_x5", "hd_listed", "mark", #","units_micro":"1200000000","price_micro":"13450000""#)]),
          (18, G.w1, [event(18, "he_x6", "hd_safe", "convert", #","price_micro":"2000000""#)]),
          (19, G.w1, [event(19, "he_x7", "hd_safe", "payout", #","amount_minor":"1500000","units_micro":"1""#)]),
          (20, G.w1, [event(20, "he_x8", "hd_listed", "writeoff", #","amount_minor":"1""#)]),
          (21, G.w1, [event(21, "he_x9", "hd_listed", "sell", #","amount_minor":"-1""#)]),
          (22, G.w1, [event(22, "he_x10", "hd_listed", "buy", on: "2026-02-30", #","amount_minor":"100""#)]),
        ]),
      FoldGoldenCase(
        name: "holding-event-void-and-rewrite",
        note:
          "The last holding_event for an id wins; a void is a second write with void:true, and the event keeps the seq it first had, so its place among the events of a day does not move.",
        blobs: [
          (1, G.w1, [listed(1)]),
          (2, G.w1, [event(2, "he_1", "hd_listed", "buy", #","units_micro":"1200000000","amount_minor":"1224000""#)]),
          (3, G.w1, [event(3, "he_2", "hd_listed", "mark", #","price_micro":"13450000""#)]),
          (
            4, G.w2,
            [op(4, "holding_event", #"{"id":"he_1","holding":"hd_listed","on":"2026-10-09","kind":"buy","units_micro":"1200000000","amount_minor":"1224000","void":true}"#, at: "2026-01-01T00:00:00.000Z")]
          ),
          (5, G.w1, [event(5, "he_2", "hd_listed", "mark", on: "2026-10-10", #","value_minor":"1620000""#)]),
        ]),
      FoldGoldenCase(
        name: "holding-event-unknown-holding",
        note:
          "An event for a holding no holding_set introduced is unknown_entity and is ignored (the check-in rule). The holding arriving later does not bring it back; its id is free to use.",
        blobs: [
          (1, G.w1, [event(1, "he_1", "hd_late", "buy", #","amount_minor":"100""#)]),
          (2, G.w1, [op(2, "holding_set", #"{"id":"hd_late","name":"Lumen Data","kind":"private","currency":"USD","active":true}"#)]),
          (3, G.w1, [event(3, "he_2", "hd_late", "buy", #","amount_minor":"555000""#)]),
          (4, G.w1, [event(4, "he_1", "hd_late", "mark", #","price_micro":"150000000""#)]),
        ]),
      FoldGoldenCase(
        name: "holding-event-under-another-holding",
        note: "An event id that comes back under another holding is invalid_payload, and the event stays where it was.",
        blobs: [
          (1, G.w1, [listed(1)]), (2, G.w1, [safe(2)]),
          (3, G.w1, [event(3, "he_1", "hd_listed", "buy", #","amount_minor":"1224000""#)]),
          (4, G.w2, [event(4, "he_1", "hd_safe", "buy", #","amount_minor":"1000000""#)]),
          (5, G.w1, [event(5, "he_1", "hd_listed", "buy", #","amount_minor":"1230000""#)]),
        ]),
      FoldGoldenCase(
        name: "statement-newer-then-older",
        note:
          "Among live statements a connection keeps the one with the greatest as_of. An older one arriving later is ignored with no notice; on the same as_of the later position wins. Connections are apart.",
        blobs: [
          (1, G.w1, [statement(1, "bs_9", asOf: "2026-10-09", positions: [position, short], cash: #"[{"c":"AED","m":"108664"},{"c":"USD","m":"-2500"}]"#)]),
          (2, G.w2, [statement(2, "bs_8", asOf: "2026-10-08", positions: [], cash: "[]")]),
          (3, G.w2, [statement(3, "bs_other", connection: "bc_2", asOf: "2026-10-01", positions: [short], cash: "[]")]),
          (4, G.w1, [statement(4, "bs_other2", connection: "bc_2", asOf: "2026-10-01", positions: [], at: "2026-01-01T00:00:00.000Z")]),
        ]),
      FoldGoldenCase(
        name: "statement-removed",
        note:
          "A removal is final. It replaces the kept statement whatever its as_of (bs_r8 is a day older than bs_9), and from then on every statement for the connection is ignored with no notice: a second removal, an older statement, a newer one. Reconnecting uses a new connection id, which shows.",
        blobs: [
          (1, G.w1, [statement(1, "bs_9", asOf: "2026-10-09")]),
          (2, G.w1, [statement(2, "bs_r8", asOf: "2026-10-08", positions: [], cash: "[]", #","removed":true"#)]),
          (3, G.w1, [statement(3, "bs_r9", asOf: "2026-10-09", positions: [], cash: "[]", #","removed":true"#)]),
          (4, G.w2, [statement(4, "bs_7", asOf: "2026-10-07")]),
          (5, G.w1, [statement(5, "bs_gone", connection: "bc_2", asOf: "2026-10-09")]),
          (6, G.w1, [statement(6, "bs_gone_r", connection: "bc_2", asOf: "2026-10-09", positions: [], cash: "[]", #","removed":true"#)]),
          (7, G.w1, [statement(7, "bs_back", connection: "bc_2", asOf: "2026-10-12", positions: [short], cash: "[]")]),
          (8, G.w2, [statement(8, "bs_new", connection: "bc_3", asOf: "2026-10-12", positions: [short], cash: "[]")]),
        ]),
      FoldGoldenCase(
        name: "statement-removal-carries-nothing",
        note:
          "A removal carries no positions and no cash: one with rows is invalid_payload and the connection keeps what it had. A live statement written after a removal raises no notice either: the race of one phone disconnecting while another refreshes is ordinary.",
        blobs: [
          (1, G.w1, [statement(1, "bs_1", asOf: "2026-10-09")]),
          (2, G.w1, [statement(2, "bs_rx1", asOf: "2026-10-09", #","removed":true"#)]),
          (3, G.w1, [statement(3, "bs_rx2", asOf: "2026-10-09", positions: [], #","removed":true"#)]),
          (4, G.w1, [statement(4, "bs_rx3", asOf: "2026-10-09", cash: "[]", #","removed":true"#)]),
          (5, G.w2, [statement(5, "bs_r", asOf: "2026-10-09", positions: [], cash: "[]", #","removed":true"#)]),
          (6, G.w1, [statement(6, "bs_2", asOf: "2026-10-12")]),
        ]),
      FoldGoldenCase(
        name: "statement-keys-and-repeats",
        note:
          "A position key is 1-40 bytes of printable ASCII (0x20 to 0x7E) with no space at either end, so two keys are the same exactly when their bytes are: a composed and a decomposed letter, or a tab, are refused. Two positions with one key, or two cash rows with one currency, are invalid_payload; keys that differ only in case are two keys.",
        blobs: [
          (1, G.w1, [statement(1, "bs_1", asOf: "2026-10-09", positions: [position, #"{"k":"SMPL B.ARCA ~!{}","s":"SMPL B","n":"Sample Fund","a":"fund","c":"USD","u":"1","p":"1","b":"1"}"#])]),
          (2, G.w1, [statement(2, "bs_k1", asOf: "2026-10-10", positions: [position, position])]),
          (3, G.w1, [statement(3, "bs_k2", asOf: "2026-10-10", cash: #"[{"c":"AED","m":"1"},{"c":"USD","m":"2"},{"c":"AED","m":"3"}]"#)]),
          (4, G.w1, [statement(4, "bs_k3", asOf: "2026-10-10", positions: [#"{"k":"100002 ","s":"SMPL","n":"Sample Fund","a":"fund","c":"USD","u":"1","p":"1","b":"1"}"#])]),
          (5, G.w1, [statement(5, "bs_k4", asOf: "2026-10-10", positions: [#"{"k":" ","s":"SMPL","n":"Sample Fund","a":"fund","c":"USD","u":"1","p":"1","b":"1"}"#])]),
          (6, G.w1, [statement(6, "bs_k5", asOf: "2026-10-10", positions: [#"{"k":"CAF\u00c9","s":"SMPL","n":"Sample Fund","a":"fund","c":"USD","u":"1","p":"1","b":"1"}"#])]),
          (7, G.w1, [statement(7, "bs_k6", asOf: "2026-10-10", positions: [#"{"k":"CAFE\u0301","s":"SMPL","n":"Sample Fund","a":"fund","c":"USD","u":"1","p":"1","b":"1"}"#])]),
          (8, G.w1, [statement(8, "bs_k7", asOf: "2026-10-10", positions: [#"{"k":"k\tk","s":"SMPL","n":"Sample Fund","a":"fund","c":"USD","u":"1","p":"1","b":"1"}"#])]),
          (
            9, G.w1,
            [
              statement(
                9, "bs_k8", asOf: "2026-10-10",
                positions: [
                  #"{"k":"ab","s":"SMPL","n":"Sample Fund","a":"fund","c":"USD","u":"1","p":"1","b":"1"}"#,
                  #"{"k":"AB","s":"SMPL","n":"Sample Fund","a":"fund","c":"USD","u":"2","p":"1","b":"2"}"#,
                ], cash: #"[{"c":"AED","m":"1"},{"c":"USD","m":"2"}]"#)
            ]
          ),
        ]),
      FoldGoldenCase(
        name: "text-edges",
        note:
          "A broker's symbol and market, and a holding's market, have no space at either end; a space inside is kept. Each such op is invalid_payload and installs nothing.",
        blobs: [
          (1, G.w1, [statement(1, "bs_1", asOf: "2026-10-09", positions: [#"{"k":"100002","s":"SMPL B","n":"Sample Fund","m":"NYSE ARCA","a":"fund","c":"USD","u":"1","p":"1","b":"1"}"#])]),
          (2, G.w1, [statement(2, "bs_t1", asOf: "2026-10-10", positions: [#"{"k":"100002","s":"SMPL ","n":"Sample Fund","a":"fund","c":"USD","u":"1","p":"1","b":"1"}"#])]),
          (3, G.w1, [statement(3, "bs_t2", asOf: "2026-10-10", positions: [#"{"k":"100002","s":" ","n":"Sample Fund","a":"fund","c":"USD","u":"1","p":"1","b":"1"}"#])]),
          (4, G.w1, [statement(4, "bs_t3", asOf: "2026-10-10", positions: [#"{"k":"100002","s":"SMPL","n":"Sample Fund","m":" NYSE","a":"fund","c":"USD","u":"1","p":"1","b":"1"}"#])]),
          (5, G.w1, [op(5, "holding_set", #"{"id":"hd_m1","name":"Example Holdings","kind":"listed","currency":"AED","market":"NASDAQ DUBAI","active":true}"#)]),
          (6, G.w1, [op(6, "holding_set", #"{"id":"hd_m2","name":"Example Holdings","kind":"listed","currency":"AED","market":"DFM ","active":true}"#)]),
          (7, G.w1, [op(7, "holding_set", #"{"id":"hd_m1","name":"Example Holdings","kind":"listed","currency":"AED","market":" ","active":true}"#)]),
        ]),
      FoldGoldenCase(
        name: "holding-event-dates",
        note:
          "holding_event.on takes 1900-01-01 to 2099-12-31, read as a calendar day (1900 is not a leap year): a purchase can predate 2000. Every other date in the log keeps 2000 to 2099.",
        blobs: [
          (1, G.w1, [listed(1)]),
          (2, G.w1, [event(2, "he_1900", "hd_listed", "buy", on: "1900-01-01", #","amount_minor":"100""#)]),
          (3, G.w1, [event(3, "he_1999", "hd_listed", "buy", on: "1999-12-31", #","units_micro":"1000000","amount_minor":"100""#)]),
          (4, G.w1, [event(4, "he_2099", "hd_listed", "writeoff", on: "2099-12-31")]),
          (5, G.w1, [event(5, "he_x1", "hd_listed", "buy", on: "1899-12-31", #","amount_minor":"100""#)]),
          (6, G.w1, [event(6, "he_x2", "hd_listed", "buy", on: "2100-01-01", #","amount_minor":"100""#)]),
          (7, G.w1, [event(7, "he_x3", "hd_listed", "buy", on: "1900-02-29", #","amount_minor":"100""#)]),
          (8, G.w1, [event(8, "he_1904", "hd_listed", "mark", on: "1904-02-29", #","price_micro":"1000000""#)]),
          (9, G.w1, [statement(9, "bs_old", asOf: "1999-12-31")]),
        ]),
      FoldGoldenCase(
        name: "statement-shapes",
        note:
          "A statement with a broken row is invalid_payload as a whole and the connection keeps what it had: no row is taken alone. Units and cost may be negative (a short position); a price may not.",
        blobs: [
          (1, G.w1, [statement(1, "bs_1", asOf: "2026-10-09", positions: [short])]),
          (2, G.w1, [statement(2, "bs_x1", asOf: "2026-10-10", positions: [position, #"{"k":"","s":"EXMPL","n":"Example Holdings","a":"stock","c":"USD","u":"1","p":"1","b":"1"}"#])]),
          (3, G.w1, [statement(3, "bs_x2", asOf: "2026-10-10", positions: [#"{"k":"100002","s":"EXMPL","n":"Example Holdings","a":"stock","c":"USD","u":"1","p":"-1","b":"1"}"#])]),
          (4, G.w1, [statement(4, "bs_x3", asOf: "2026-10-10", positions: [#"{"k":"100002","s":"EXMPL","n":"Example Holdings","a":"share","c":"USD","u":"1","p":"1","b":"1"}"#])]),
          (5, G.w1, [statement(5, "bs_x4", asOf: "2026-10-10", cash: #"[{"c":"aed","m":"1"}]"#)]),
          (6, G.w1, [statement(6, "bs_x5", asOf: "2026-10-10", cash: #"[{"c":"AED","m":"10.50"}]"#)]),
          (7, G.w1, [op(7, "broker_statement", #"{"id":"bs_x6","connection":"bc_1","broker":"other","label":"Interactive Brokers","as_of":"2026-10-10","base":"USD","positions":[],"cash":[]}"#)]),
          (8, G.w1, [op(8, "broker_statement", #"{"id":"bs_x7","connection":"bc_1","broker":"ibkr","label":"Interactive Brokers","as_of":"2026-10-10","base":"USD","cash":[]}"#)]),
          (9, G.w1, [statement(9, "bs_x8", asOf: "2026-10-10", #","removed":"yes""#)]),
        ]),
      FoldGoldenCase(
        name: "investments-beside-money",
        note:
          "The three kinds beside the rest of a ledger: they add their own sections to the witness and touch nothing else. Several of them in one blob apply in order.",
        blobs: [
          (1, G.w1, [G.op("home_currency_set", #"{"currency":"AED"}"#, id: "op-inv-1")]),
          (2, G.w1, [G.op("rate_set", #"{"currency":"USD","rate_micro":"3672500"}"#, id: "op-inv-2")]),
          (
            3, G.w1,
            [
              safe(3), event(4, "he_1", "hd_safe", "buy", on: "2025-03-14", #","amount_minor":"1000000""#),
              event(5, "he_2", "hd_safe", "mark", on: "2026-03-14", #","value_minor":"1000000""#),
            ]
          ),
          (4, G.w1, [statement(6, "bs_1", asOf: "2026-10-09")]),
        ]),
    ])
}

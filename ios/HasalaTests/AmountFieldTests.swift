import HasalaDesign
import HasalaMocks
import HasalaModels
import Testing

@testable import Hasala

@MainActor
@Suite("Amount fields")
struct AmountFieldTests {
  @Test func theProjectEditorAsksBeforeDiscardingOnlyAfterAChange() {
    let app = AppModel(store: InMemoryLedger())
    let fresh = ProjectEditorModel(app: app, project: nil)
    #expect(!fresh.isDirty)
    #expect(fresh.discardTitle == "Discard this project?")
    fresh.name = "Kitchen"
    #expect(fresh.isDirty)
    fresh.name = ""
    #expect(!fresh.isDirty)
    fresh.hasStart = true
    #expect(fresh.isDirty)
    fresh.hasStart = false
    fresh.budgetText = "5"
    #expect(fresh.isDirty)

    let trip = ProjectEditorModel(app: app, project: "japan")
    #expect(!trip.isDirty)
    #expect(trip.discardTitle == "Discard these changes?")
    trip.budgetText = "12,000"
    #expect(!trip.isDirty)
    trip.budgetText = "11,000"
    #expect(trip.isDirty)
    trip.budgetText = "12,000"
    trip.countInPlan.toggle()
    #expect(trip.isDirty)
  }

  @Test func savingTheSameCategoryAuthorsNothing() throws {
    let app = AppModel(store: InMemoryLedger())
    let sorted = try #require(app.store.state.txns.first { !$0.inReview && $0.categoryID != nil })
    let detail = try #require(TransactionEngine.detail(sorted.id, app.store.state, now: app.store.now))
    let current = try #require(detail.category?.id)
    #expect(!CategoryPickerView.changes(detail, to: current, alwaysUse: false))
    let other = try #require(app.store.state.categories.first { $0.id != current })
    #expect(CategoryPickerView.changes(detail, to: other.id, alwaysUse: false))
    var inReview = detail
    inReview.needsReview = true
    #expect(CategoryPickerView.changes(inReview, to: current, alwaysUse: false))
    var byHand = detail
    byHand.sortedByRule = false
    #expect(CategoryPickerView.changes(byHand, to: current, alwaysUse: true))
    var byRule = detail
    byRule.sortedByRule = true
    #expect(!CategoryPickerView.changes(byRule, to: current, alwaysUse: true))
  }
}

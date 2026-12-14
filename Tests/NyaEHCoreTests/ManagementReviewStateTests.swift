import Testing
@testable import NyaEHCore

@MainActor
struct ManagementReviewStateTests {
    @MainActor
    private final class Queue {
        var visible = ["a", "b", "c", "d"]
        var previews = ["a": "A", "b": "B", "c": "C", "d": "D"]
        var submissions: [String] = []
        var finish: ((ManagementReviewResult) -> Void)?

        var source: ManagementReviewSource<String> {
            ManagementReviewSource(ids: { _ in self.visible },
                                   resolve: { _, id in self.previews[id] },
                                   decide: { preview, accepted, completion in
                self.submissions.append((accepted ? "+" : "-") + preview)
                self.finish = completion
            })
        }
    }

    @Test func failuresStayPinnedAndRetriesSubmitOnlyOnce() {
        let queue = Queue()
        let state = ManagementReviewState<String>()
        state.choose(.right, "b", in: queue.source)
        state.submit(accept: true, in: queue.source)
        state.submit(accept: false, in: queue.source)
        state.choose(.left, "a", in: queue.source)
        #expect(state.saving)
        #expect(queue.submissions == ["+B"])
        queue.finish?(.failed("busy"))
        #expect(state.error == "busy")
        #expect(!state.saving)
        #expect(state.side == .right)
        #expect(state.preview == "B")
        #expect(state.completed == 0)
        state.submit(accept: false, in: queue.source)
        #expect(queue.submissions == ["+B", "-B"])
        #expect(state.error == nil)
    }

    @Test func advancesPastConflictingSuggestionsAndKeepsLastCreatedGroup() {
        let queue = Queue()
        let state = ManagementReviewState<String>()
        state.choose(.left, "b", in: queue.source)
        state.submit(accept: true, in: queue.source)
        queue.visible = ["a", "d"]
        queue.previews["b"] = nil
        queue.previews["c"] = nil
        state.reconcile(queue.source)
        #expect(state.preview == "B")
        queue.finish?(.success(createdID: "42"))
        #expect(state.preview == "D")
        #expect(state.createdID == "42")
        state.submit(accept: false, in: queue.source)
        queue.visible = ["a"]
        queue.finish?(.success(createdID: nil))
        #expect(state.preview == "A")
        state.submit(accept: false, in: queue.source)
        queue.visible = []
        queue.finish?(.success(createdID: nil))
        #expect(state.preview == nil)
        #expect(state.createdID == "42")
        #expect(state.completed == 3)
    }

    @Test func staleDecisionRefreshesPreviewAndRequiresAnotherDecision() {
        let queue = Queue()
        let state = ManagementReviewState<String>()
        state.choose(.left, nil, in: queue.source)
        queue.previews["a"] = "A2"
        queue.visible = ["b", "d"]
        state.reconcile(queue.source)
        #expect(state.preview == "A")
        state.submit(accept: true, in: queue.source)
        queue.finish?(.stale)
        #expect(state.changed)
        #expect(state.preview == "A2")
        #expect(state.completed == 0)
        #expect(queue.submissions == ["+A"])
        queue.previews["a"] = nil
        state.reconcile(queue.source)
        #expect(state.preview == "B")
        #expect(state.changed)
    }

    @Test func lateDecisionCannotReplaceNewReview() {
        let queue = Queue()
        let state = ManagementReviewState<String>()
        state.choose(.left, nil, in: queue.source)
        state.submit(accept: false, in: queue.source)
        let previous = queue.finish
        state.close()
        state.choose(.right, "b", in: queue.source)
        state.submit(accept: true, in: queue.source)
        previous?(.success(createdID: nil))
        #expect(state.saving)
        #expect(state.preview == "B")
        #expect(state.completed == 0)
        queue.finish?(.failed("error"))
        #expect(state.error == "error")
        #expect(!state.saving)
    }
}

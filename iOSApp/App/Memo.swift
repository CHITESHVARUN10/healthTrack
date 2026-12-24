import Foundation

/// Remembers the last answer until what it depends on changes, so redrawing a screen (typing in a search field,
/// switching a filter) doesn't work the same thing out again. Keep it in `@State`.
@MainActor
final class Memo<Value> {
    private var key: AnyHashable?
    private var answer: Value?

    func value(for key: some Hashable, _ make: () -> Value) -> Value {
        if let answer, self.key == AnyHashable(key) { return answer }
        let new = make()
        self.key = AnyHashable(key)
        answer = new
        return new
    }
}

/// Scroll intent shared by local private chat and the PC conversation.
/// A growing reply must not be mistaken for the person scrolling upwards.
struct ChatFollowState: Equatable {
    private(set) var followsLatest = true
    private(set) var hasUnread = false
    private var userScrolling = false
    private var nearBottom = true

    mutating func interaction(_ active: Bool) {
        userScrolling = active
        if !active && nearBottom { jumpToLatest() }
    }
    mutating func measure(nearBottom: Bool) {
        self.nearBottom = nearBottom
        if userScrolling {
            followsLatest = nearBottom
            if nearBottom { hasUnread = false }
        }
    }
    mutating func receivedContent() {
        if !followsLatest { hasUnread = true }
    }
    mutating func browseEarlier() {
        userScrolling = false
        followsLatest = false
        nearBottom = false
    }
    mutating func jumpToLatest() {
        userScrolling = false
        nearBottom = true
        followsLatest = true
        hasUnread = false
    }
}

import XCTest
@testable import NotificationTicker

final class MessageDeduplicatorTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "MessageDeduplicatorTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testSuppressesSameTextWithinWindow() {
        let deduplicator = MessageDeduplicator(defaults: defaults)
        let now = Date()

        XCTAssertTrue(deduplicator.shouldEmit("同じ本文", now: now))
        XCTAssertFalse(deduplicator.shouldEmit("同じ本文", now: now.addingTimeInterval(60 * 60)))
        XCTAssertFalse(
            deduplicator.shouldEmit("同じ本文", now: now.addingTimeInterval(23 * 60 * 60))
        )
    }

    func testAllowsSameTextAfterWindow() {
        let deduplicator = MessageDeduplicator(defaults: defaults)
        let now = Date()

        XCTAssertTrue(deduplicator.shouldEmit("同じ本文", now: now))
        XCTAssertTrue(
            deduplicator.shouldEmit("同じ本文", now: now.addingTimeInterval(24 * 60 * 60 + 1))
        )
    }

    func testTreatsWhitespaceDifferencesAsSameText() {
        let deduplicator = MessageDeduplicator(defaults: defaults)
        let now = Date()

        XCTAssertTrue(deduplicator.shouldEmit("見出し  •  本文", now: now))
        XCTAssertFalse(deduplicator.shouldEmit("見出し • 本文", now: now))
    }

    func testDistinguishesDifferentText() {
        let deduplicator = MessageDeduplicator(defaults: defaults)
        let now = Date()

        XCTAssertTrue(deduplicator.shouldEmit("本文A", now: now))
        XCTAssertTrue(deduplicator.shouldEmit("本文B", now: now))
    }

    func testAllowsWaitingNoticesToRepeatAfterShortWindow() {
        let deduplicator = MessageDeduplicator(defaults: defaults)
        let now = Date()
        let text = "許可待ち: 通知ウィジェット  •  Bash の実行を待っています"

        XCTAssertTrue(deduplicator.shouldEmit(text, now: now))
        // 連投は抑える。
        XCTAssertFalse(deduplicator.shouldEmit(text, now: now.addingTimeInterval(60)))
        // 2時間以内は、同じ文面を流さない。
        XCTAssertFalse(deduplicator.shouldEmit(text, now: now.addingTimeInterval(2 * 60 * 60 - 1)))
        // 抑えたときも、そこから2時間を測り直す。
        XCTAssertFalse(deduplicator.shouldEmit(text, now: now.addingTimeInterval(2 * 60 * 60 + 1)))
        // 最後に届いてから2時間を過ぎたら、再び流す。
        XCTAssertTrue(deduplicator.shouldEmit(text, now: now.addingTimeInterval(4 * 60 * 60 + 2)))
    }

    func testHourlyTaskNoticeStaysBlockedUntilTwoQuietHours() {
        let deduplicator = MessageDeduplicator(defaults: defaults)
        let now = Date()
        let text = "スケジュール済みタスクが完了しました  •  “【毎日】テスターのお礼下書き”"

        XCTAssertTrue(deduplicator.shouldEmit(text, now: now))
        for hour in 1...30 {
            XCTAssertFalse(deduplicator.shouldEmit(text, now: now.addingTimeInterval(Double(hour) * 60 * 60)))
        }
        // 測り直した時刻は再起動しても残る。
        let restarted = MessageDeduplicator(defaults: defaults)
        XCTAssertFalse(restarted.shouldEmit(text, now: now.addingTimeInterval(31 * 60 * 60)))
        XCTAssertTrue(restarted.shouldEmit(text, now: now.addingTimeInterval(33 * 60 * 60 + 1)))
    }

    func testFeedHeadlineContainingMachiStaysBlockedForADay() {
        let deduplicator = MessageDeduplicator(defaults: defaults)
        let now = Date()
        // ニュースの見出しに「待ち」が含まれていても、フィード由来は短い窓にしない。
        let headline = "11:42  •  窓口での待ち時間のイライラ、AI作成のBGMで軽減なるか　東京・港区が実証実験"

        XCTAssertTrue(deduplicator.shouldEmit(headline, allowsRecurring: false, now: now))
        XCTAssertFalse(deduplicator.shouldEmit(headline, allowsRecurring: false, now: now.addingTimeInterval(5 * 60)))
        XCTAssertFalse(deduplicator.shouldEmit(headline, allowsRecurring: false, now: now.addingTimeInterval(6 * 60 * 60)))
        // 単なる「待ち」は、そもそも繰り返し通知の目印とみなさない。
        XCTAssertFalse(MessageDeduplicator.isRecurring(headline))
        XCTAssertTrue(MessageDeduplicator.isRecurring("許可待ち: 通知ウィジェット"))
        XCTAssertTrue(MessageDeduplicator.isRecurring("Bash の実行を待っています"))
        XCTAssertTrue(MessageDeduplicator.isRecurring("スケジュール済みタスクが完了しました  •  “【毎日】TapBar テスターのお礼下書き”"))
    }

    func testKeepsLongWindowForOrdinaryNotices() {
        let deduplicator = MessageDeduplicator(defaults: defaults)
        let now = Date()

        XCTAssertTrue(deduplicator.shouldEmit("ビルドが完了しました", now: now))
        XCTAssertFalse(
            deduplicator.shouldEmit("ビルドが完了しました", now: now.addingTimeInterval(60 * 60))
        )
    }

    func testIgnoresEmptyText() {
        let deduplicator = MessageDeduplicator(defaults: defaults)

        XCTAssertFalse(deduplicator.shouldEmit("   "))
    }

    func testKeepsRecordAcrossRestarts() {
        let now = Date()
        XCTAssertTrue(MessageDeduplicator(defaults: defaults).shouldEmit("再起動テスト", now: now))

        let restarted = MessageDeduplicator(defaults: defaults)
        XCTAssertFalse(restarted.shouldEmit("再起動テスト", now: now.addingTimeInterval(60)))
    }
}

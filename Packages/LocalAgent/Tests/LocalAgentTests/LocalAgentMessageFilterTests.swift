import XCTest
import Postbox
import TelegramCore
@testable import LocalAgent

final class LocalAgentMessageFilterTests: LocalAgentTestCase {
    func testCatchUpSkipsUnwatchedPayloadsButAdvancesPastThem() {
        let account = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(2))
        let chat = group.toInt64()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let watches = [
            LocalAgentHookWatch(id: 1, event: "message_received", chats: nil, since: now),
            LocalAgentHookWatch(id: 2, event: "mention_received", chats: [chat], since: now)
        ]
        let watched = LocalAgentMessageHooks.WatchedEvents(watches, chat: chat, kind: "group")
        func candidate(_ id: Int32, _ attributes: [MessageAttribute], media: [Media] = []) -> LocalAgentHookCandidate {
            let message = Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: group, namespace: Namespaces.Message.Cloud, id: id),
                                  globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: Int32(now.timeIntervalSince1970),
                                  flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                                  author: nil, text: "sample \(id)", attributes: attributes, media: media, peers: SimpleDictionary(),
                                  associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                                  associatedThreadInfo: nil, associatedStories: [:])
            return LocalAgentMessageHooks.candidate(message, title: "Test", accountPeerId: account, watched: watched)
        }
        let voice = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1),
                                      previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: 10,
                                      attributes: [.Audio(isVoice: true, duration: 3, title: nil, performer: nil, waveform: nil)], alternativeRepresentations: [])
        let mention = candidate(1, [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false)], media: [voice])
        let ordinary = candidate(2, [])
        XCTAssertTrue(ordinary.payload.isEmpty)
        let plan = LocalAgentHookCatchUp.plan(chat: chat, kind: "group", title: "Test", candidates: [mention, ordinary], watches: watches, cursor: 0, top: 2, now: now)
        XCTAssertEqual(plan.cursor, 2)
        XCTAssertEqual(plan.deliveries.map(\.event), ["mention_received"])
        let messages = plan.deliveries.first?.messageList
        XCTAssertEqual(messages?.compactMap { $0["id"] as? Int }, [1])
        XCTAssertEqual(messages?.first?["seconds"] as? Int, 3)
    }

    func testFilteredPagesStartAtTheRequestedEdgeAndKeepTheCursor() throws {
        let messages = (1 ... 105).map { id in
            LocalAgentMessage(id: Int32(id), date: Int32(id), from: "Sender", outgoing: id.isMultiple(of: 2), text: "Sample")
        }
        var filter = LocalAgentSearchFilter()
        filter.outgoing = true
        for forward in [true, false] {
            let result = try LocalAgentFilteredHistory.read(filter: filter, limit: 2, forward: forward, anchor: nil) { size, _ in
                XCTAssertEqual(size, 100)
                return .success(LocalAgentHistoryPage(messages: messages))
            }.get()
            XCTAssertEqual(result.messages.map(\.id), forward ? [2, 4] : [104, 102])
            XCTAssertEqual(result.scanned, 4)
            XCTAssertEqual(result.next, forward ? 4 : 102)
        }
    }

    func testContentTypesUseTelegramMediaAndEntities() {
        let id = MediaId(namespace: 0, id: 1)
        func file(_ mime: String, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
            TelegramMediaFile(fileId: id, partialReference: nil, resource: LocalFileMediaResource(fileId: 1),
                              previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                              mimeType: mime, size: 10, attributes: attributes, alternativeRepresentations: [])
        }
        func types(_ text: String, _ media: [Media], _ tags: MessageTags = []) -> Set<LocalAgentContentType> {
            let peer = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(1))
            let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 1),
                                  globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0,
                                  flags: [], tags: tags, globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                                  author: nil, text: text, attributes: [], media: media, peers: SimpleDictionary(),
                                  associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                                  associatedThreadInfo: nil, associatedStories: [:])
            return TelegramAgentEnvironment.details(message).types
        }
        let photo = TelegramMediaImage(imageId: id, representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let poll = TelegramMediaPoll(pollId: id, publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Question",
                                     textEntities: [], options: [], correctAnswers: nil, results: TelegramMediaPollResults(
                                        voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                                     isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        let video = TelegramMediaFileAttribute.Video(duration: 1, size: PixelDimensions(width: 10, height: 10), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)
        XCTAssertEqual(types("hello", []), [.text])
        XCTAssertEqual(types("example.org", [], .webPage), [.text, .link])
        XCTAssertEqual(types("example.org", [photo], .webPage), [.photo, .link])
        XCTAssertEqual(types("", [poll]), [.poll])
        XCTAssertEqual(types("", [file("video/mp4", [video])]), [.video])
        XCTAssertEqual(types("", [file("audio/ogg", [.Audio(isVoice: true, duration: 2, title: nil, performer: nil, waveform: nil)])]), [.voice])
        XCTAssertEqual(types("", [file("audio/flac", [])]), [.audio])
        XCTAssertEqual(types("", [file("application/pdf", [])]), [.file])
        XCTAssertEqual(types("", [file("video/webm", [.Sticker(displayText: "", packReference: nil, maskData: nil), video])]), [.sticker])
    }

    func testForwardOriginsAreTheForwardsAuthorAndSourceChannel() {
        let user = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5)), accessHash: nil, firstName: "Alice", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let channel = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(7)), accessHash: nil, title: "News", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        func message(_ forward: MessageForwardInfo?) -> Message {
            let peer = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(1))
            return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 1),
                           globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0,
                           flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: forward,
                           author: nil, text: "", attributes: [], media: [], peers: SimpleDictionary(),
                           associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                           associatedThreadInfo: nil, associatedStories: [:])
        }
        func forward(author: Peer?, source: Peer?, signature: String? = nil) -> MessageForwardInfo {
            MessageForwardInfo(author: author, source: source, sourceMessageId: nil, date: 0, authorSignature: signature, psaType: nil, flags: [])
        }
        XCTAssertNil(TelegramAgentEnvironment.details(message(nil)).forwardOrigins)
        XCTAssertEqual(TelegramAgentEnvironment.details(message(forward(author: user, source: nil))).forwardOrigins, [user.id.toInt64()])
        XCTAssertEqual(TelegramAgentEnvironment.details(message(forward(author: channel, source: channel))).forwardOrigins, [channel.id.toInt64()])
        XCTAssertEqual(TelegramAgentEnvironment.forwardOrigins(message(forward(author: user, source: channel))), [user.id.toInt64(), channel.id.toInt64()])
        XCTAssertEqual(TelegramAgentEnvironment.forwardOrigins(message(forward(author: nil, source: nil, signature: "Hidden"))), [])

        let alice = LocalAgentChat(id: String(user.id.toInt64()), title: "Alice", kind: .user, username: nil, unread: nil)
        let news = LocalAgentChat(id: String(channel.id.toInt64()), title: "News", kind: .channel, username: nil, unread: nil)
        let origins: [Set<Int64>?] = [nil, [user.id.toInt64()], []]
        let table: [(LocalAgentForwardFilter, [Bool])] = [
            (LocalAgentForwardFilter(only: true), [false, true, true]),
            (LocalAgentForwardFilter(only: false), [true, false, false]),
            (LocalAgentForwardFilter(only: true, source: alice), [false, true, false]),
            (LocalAgentForwardFilter(only: false, source: alice), [true, false, true]),
            (LocalAgentForwardFilter(only: true, source: news), [false, false, false])
        ]
        for (filter, expected) in table {
            XCTAssertEqual(origins.map(filter.matches), expected, filter.key)
        }
    }
}

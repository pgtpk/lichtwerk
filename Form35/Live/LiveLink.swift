import Foundation
@preconcurrency import MultipeerConnectivity

/// Die Leitung zwischen iPhone und iPad im lokalen Netz, ohne Server. Verschlüsselt; die Kamera muss jede
/// Verbindung ausdrücklich annehmen.
final class LiveLink: NSObject, @unchecked Sendable {
    enum Role: Sendable {
        /// Das iPhone: macht sich sichtbar und wartet auf eine Einladung.
        case camera
        /// Das iPad: sucht Kameras und lädt eine ein.
        case monitor
    }

    struct Peer: Identifiable, Hashable, Sendable {
        let id: String
    }

    enum Event: Sendable {
        case found([Peer])
        /// Ein Monitor möchte sich verbinden. Die Antwort entscheidet.
        case invitation(name: String, respond: @Sendable (Bool) -> Void)
        case connecting(String)
        case connected(String)
        case disconnected
        case packet(LivePacket)
    }

    private let role: Role
    private let me: MCPeerID
    private let session: MCSession
    private let lock = NSLock()
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var found: [String: MCPeerID] = [:]
    private var handler: (@Sendable (Event) -> Void)?
    private var running = false

    init(role: Role, name: String) {
        self.role = role
        me = MCPeerID(displayName: String(name.prefix(60)))
        session = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .required)
        super.init()
        session.delegate = self
    }

    func setHandler(_ handler: @escaping @Sendable (Event) -> Void) {
        lock.withLock { self.handler = handler }
    }

    private func emit(_ event: Event) {
        let handler = lock.withLock { self.handler }
        handler?(event)
    }

    func start() {
        let already = lock.withLock { () -> Bool in
            defer { running = true }
            return running
        }
        guard !already else { return }
        switch role {
        case .camera:
            let advertiser = MCNearbyServiceAdvertiser(
                peer: me, discoveryInfo: ["v": "\(LiveProtocol.version)"], serviceType: LiveProtocol.service
            )
            advertiser.delegate = self
            advertiser.startAdvertisingPeer()
            lock.withLock { self.advertiser = advertiser }
        case .monitor:
            let browser = MCNearbyServiceBrowser(peer: me, serviceType: LiveProtocol.service)
            browser.delegate = self
            browser.startBrowsingForPeers()
            lock.withLock { self.browser = browser }
        }
    }

    func stop() {
        let (advertiser, browser) = lock.withLock { () -> (MCNearbyServiceAdvertiser?, MCNearbyServiceBrowser?) in
            running = false
            found = [:]
            defer {
                self.advertiser = nil
                self.browser = nil
            }
            return (self.advertiser, self.browser)
        }
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session.disconnect()
    }

    /// Lädt eine gefundene Kamera ein.
    func invite(_ peer: Peer) {
        let (browser, target) = lock.withLock { (self.browser, found[peer.id]) }
        guard let browser, let target else { return }
        browser.invitePeer(target, to: session, withContext: nil, timeout: 20)
    }

    var isConnected: Bool { !session.connectedPeers.isEmpty }

    /// Sendet an die Gegenstelle. Livebilder gehen ohne Wiederholung, Nachrichten zuverlässig.
    func send(_ packet: LivePacket) {
        let peers = session.connectedPeers
        guard !peers.isEmpty, let data = packet.encoded() else { return }
        try? session.send(data, toPeers: peers, with: packet.isFrame ? .unreliable : .reliable)
    }

    func disconnect() {
        session.disconnect()
    }
}

extension LiveLink: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        switch state {
        case .connecting: emit(.connecting(peerID.displayName))
        case .connected: emit(.connected(peerID.displayName))
        case .notConnected: emit(.disconnected)
        @unknown default: break
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        if let packet = LivePacket.decode(data) { emit(.packet(packet)) }
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}

    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}

    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

extension LiveLink: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        let answer = Answer(handler: invitationHandler, session: session)
        emit(.invitation(name: peerID.displayName) { accept in answer.give(accept) })
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        lock.withLock { running = false }
        emit(.disconnected)
    }

    /// Hält die Antwort auf eine Einladung fest; sie darf nur einmal gegeben werden.
    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private var handler: ((Bool, MCSession?) -> Void)?
        private let session: MCSession

        init(handler: @escaping (Bool, MCSession?) -> Void, session: MCSession) {
            self.handler = handler
            self.session = session
        }

        func give(_ accept: Bool) {
            let handler = lock.withLock { () -> ((Bool, MCSession?) -> Void)? in
                defer { self.handler = nil }
                return self.handler
            }
            handler?(accept, accept ? session : nil)
        }
    }
}

extension LiveLink: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        // Kameras mit anderer Protokollversion werden gar nicht erst angeboten.
        guard info?["v"] == "\(LiveProtocol.version)" else { return }
        let peers = lock.withLock { () -> [Peer] in
            found[peerID.displayName] = peerID
            return found.keys.sorted().map(Peer.init(id:))
        }
        emit(.found(peers))
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        let peers = lock.withLock { () -> [Peer] in
            found[peerID.displayName] = nil
            return found.keys.sorted().map(Peer.init(id:))
        }
        emit(.found(peers))
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        lock.withLock { running = false }
        emit(.disconnected)
    }
}

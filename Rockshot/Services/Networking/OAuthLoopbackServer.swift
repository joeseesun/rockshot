/**
 * [INPUT]: depends on Foundation, Darwin, AIProviderOAuthError, and AIProviderOAuthService (callbackPath, queryValue)
 * [OUTPUT]: provides OAuthLoopbackServer (cancellable POSIX 127.0.0.1 listener; 404 for stray paths, 200 light/dark HTML on /auth/callback)
 * [POS]: browser-OAuth redirect receiver in Services/Networking; owned by PendingOAuthSignIn in AIProviderOAuthService; cancel() closes the socket at once so port 1455 or the ephemeral port frees immediately
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Darwin
import Foundation

nonisolated final class OAuthLoopbackServer: @unchecked Sendable {
  let port: UInt16

  private let lock = NSLock()
  private var listenFD: Int32
  private var wakeReadFD: Int32
  private var wakeWriteFD: Int32
  private var isCancelled = false

  init(requestedPort: UInt16) throws {
    let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
    guard fd >= 0 else {
      throw AIProviderOAuthError.socketFailed("socket() errno \(errno)")
    }

    var yes: Int32 = 1
    _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
    _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))

    let flags = Darwin.fcntl(fd, F_GETFL, 0)
    if flags >= 0 {
      _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
    }

    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = requestedPort.bigEndian
    _ = "127.0.0.1".withCString { Darwin.inet_pton(AF_INET, $0, &addr.sin_addr) }

    let bindResult = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
        Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard bindResult == 0 else {
      let err = errno
      _ = Darwin.close(fd)
      if err == EADDRINUSE && requestedPort != 0 {
        throw AIProviderOAuthError.portBusy(requestedPort)
      }
      throw AIProviderOAuthError.socketFailed("bind() errno \(err)")
    }

    guard Darwin.listen(fd, 8) == 0 else {
      let err = errno
      _ = Darwin.close(fd)
      throw AIProviderOAuthError.socketFailed("listen() errno \(err)")
    }

    var boundAddr = sockaddr_in()
    var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
    let nameResult = withUnsafeMutablePointer(to: &boundAddr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
        Darwin.getsockname(fd, sockPtr, &boundLen)
      }
    }
    guard nameResult == 0 else {
      let err = errno
      _ = Darwin.close(fd)
      throw AIProviderOAuthError.socketFailed("getsockname() errno \(err)")
    }

    var pipeFDs: [Int32] = [-1, -1]
    guard Darwin.pipe(&pipeFDs) == 0 else {
      let err = errno
      _ = Darwin.close(fd)
      throw AIProviderOAuthError.socketFailed("pipe() errno \(err)")
    }
    for pfd in pipeFDs {
      let pFlags = Darwin.fcntl(pfd, F_GETFL, 0)
      if pFlags >= 0 {
        _ = Darwin.fcntl(pfd, F_SETFL, pFlags | O_NONBLOCK)
      }
    }

    self.port = UInt16(bigEndian: boundAddr.sin_port)
    self.listenFD = fd
    self.wakeReadFD = pipeFDs[0]
    self.wakeWriteFD = pipeFDs[1]
  }

  deinit {
    closeAllDescriptors()
  }
  func cancel() {
    lock.lock()
    isCancelled = true
    let fdToClose = listenFD
    listenFD = -1
    let wakeWriter = wakeWriteFD
    lock.unlock()

    if wakeWriter >= 0 {
      var byte: UInt8 = 1
      _ = Darwin.write(wakeWriter, &byte, 1)
    }
    if fdToClose >= 0 {
      _ = Darwin.close(fdToClose)
    }
  }

  private func closeAllDescriptors() {
    lock.lock()
    isCancelled = true
    let lfd = listenFD
    let rfd = wakeReadFD
    let wfd = wakeWriteFD
    listenFD = -1
    wakeReadFD = -1
    wakeWriteFD = -1
    lock.unlock()

    if lfd >= 0 { _ = Darwin.close(lfd) }
    if rfd >= 0 { _ = Darwin.close(rfd) }
    if wfd >= 0 { _ = Darwin.close(wfd) }
  }

  func waitForCallback(timeout: TimeInterval = 600) async throws -> URL {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async { [self] in
          let result = Result { try self.blockingWaitLoop(timeout: timeout) }
          self.closeAllDescriptors()
          continuation.resume(with: result)
        }
      }
    } onCancel: {
      self.cancel()
    }
  }

  private func blockingWaitLoop(timeout: TimeInterval) throws -> URL {
    let deadline = Date().addingTimeInterval(timeout)
    while true {
      let (currentListenFD, currentWakeFD, cancelled): (Int32, Int32, Bool) = {
        lock.lock()
        defer { lock.unlock() }
        return (listenFD, wakeReadFD, isCancelled)
      }()

      if cancelled || currentListenFD < 0 {
        throw AIProviderOAuthError.cancelled
      }
      let remainingMs = Int32(min(250, max(1, Int(deadline.timeIntervalSinceNow * 1000))))
      if deadline.timeIntervalSinceNow <= 0 {
        throw AIProviderOAuthError.timedOut
      }

      var pollFDs = [
        pollfd(fd: currentListenFD, events: Int16(POLLIN), revents: 0),
        pollfd(fd: currentWakeFD, events: Int16(POLLIN), revents: 0),
      ]
      let ready = Darwin.poll(&pollFDs, 2, remainingMs)
      if ready < 0 {
        if errno == EINTR { continue }
        lock.lock()
        let nowCancelled = isCancelled
        lock.unlock()
        if nowCancelled { throw AIProviderOAuthError.cancelled }
        throw AIProviderOAuthError.socketFailed("poll() errno \(errno)")
      }
      if ready == 0 { continue }
      if (pollFDs[1].revents & Int16(POLLIN | POLLHUP | POLLERR)) != 0 {
        throw AIProviderOAuthError.cancelled
      }
      guard (pollFDs[0].revents & Int16(POLLIN)) != 0 else {
        continue
      }

      let clientFD = Darwin.accept(currentListenFD, nil, nil)
      if clientFD < 0 {
        let err = errno
        if err == EWOULDBLOCK || err == EAGAIN || err == EINTR { continue }
        lock.lock()
        let nowCancelled = isCancelled
        lock.unlock()
        if nowCancelled { throw AIProviderOAuthError.cancelled }
        throw AIProviderOAuthError.socketFailed("accept() errno \(err)")
      }

      if let callbackURL = handleClientConnection(clientFD) {
        return callbackURL
      }
    }
  }

  private func handleClientConnection(_ clientFD: Int32) -> URL? {
    defer {
      _ = Darwin.shutdown(clientFD, SHUT_WR)
      _ = Darwin.close(clientFD)
    }

    let flags = Darwin.fcntl(clientFD, F_GETFL, 0)
    if flags >= 0 {
      _ = Darwin.fcntl(clientFD, F_SETFL, flags & ~O_NONBLOCK)
    }
    var yes: Int32 = 1
    _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
    var readTimeout = timeval(tv_sec: 5, tv_usec: 0)
    _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &readTimeout, socklen_t(MemoryLayout<timeval>.size))

    var buffer = [UInt8](repeating: 0, count: 8192)
    let count = Darwin.read(clientFD, &buffer, buffer.count)
    guard count > 0 else { return nil }

    let request = String(decoding: buffer.prefix(count), as: UTF8.self)
    let firstLine = request.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    let parts = firstLine.split(whereSeparator: \.isWhitespace)
    let target = parts.count >= 2 ? String(parts[1]) : "/"

    let isCallbackPath = target == AIProviderOAuthService.callbackPath
      || target.hasPrefix(AIProviderOAuthService.callbackPath + "?")
    guard isCallbackPath else {
      let notFound = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
      writeAll(Data(notFound.utf8), to: clientFD)
      return nil
    }

    let fullURL = URL(string: "http://127.0.0.1:\(port)\(target)")
    let hasError = fullURL.flatMap { AIProviderOAuthService.queryValue(in: $0, name: "error") } != nil
    let html = Self.callbackHTMLPage(isError: hasError)
    let htmlBytes = Data(html.utf8)
    let header = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(htmlBytes.count)\r\nConnection: close\r\n\r\n"
    writeAll(Data(header.utf8) + htmlBytes, to: clientFD)
    return fullURL
  }

  private func writeAll(_ data: Data, to fd: Int32) {
    data.withUnsafeBytes { rawBuffer in
      guard let base = rawBuffer.baseAddress else { return }
      var offset = 0
      while offset < rawBuffer.count {
        let written = Darwin.write(fd, base.advanced(by: offset), rawBuffer.count - offset)
        if written <= 0 { break }
        offset += written
      }
    }
  }

  private static func callbackHTMLPage(isError: Bool) -> String {
    let title = isError ? "Rockshot 授权未完成" : "Rockshot 授权完成"
    let subtitleZh = isError ? "授权未完成，请返回 Rockshot 重试。" : "Rockshot 授权完成，请返回应用（可关闭此标签页）。"
    let subtitleEn = isError ? "Sign-in was not completed. Please return to Rockshot." : "Signed in to Rockshot. You may close this tab."
    let badge = isError ? "!" : "✓"
    let accent = isError ? "#ef4444" : "#10b981"
    return """
    <!doctype html>
    <html lang="zh-CN">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width,initial-scale=1">
      <title>\(title)</title>
      <style>
        :root { color-scheme: light dark; }
        body {
          margin: 0; height: 100vh; display: grid; place-items: center;
          font: 14px/1.6 -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif;
          background: #f8fafc; color: #0f172a;
        }
        @media (prefers-color-scheme: dark) {
          body { background: #0f1115; color: #f1f5f9; }
          .card { background: rgba(255,255,255,0.04); border-color: rgba(255,255,255,0.1); }
          .en { color: #94a3b8; }
        }
        .card {
          max-width: 380px; padding: 28px 32px; border-radius: 16px; text-align: center;
          background: #ffffff; border: 1px solid rgba(15,23,42,0.09);
          box-shadow: 0 10px 30px rgba(0,0,0,0.08);
        }
        .dot {
          width: 40px; height: 40px; border-radius: 999px; margin: 0 auto 14px;
          display: grid; place-items: center; font-weight: 700; font-size: 18px;
          color: \(accent); background: \(accent)1f;
        }
        .zh { font-size: 15px; font-weight: 600; margin: 0 0 6px; }
        .en { font-size: 12.5px; color: #64748b; margin: 0; }
      </style>
    </head>
    <body>
      <div class="card">
        <div class="dot">\(badge)</div>
        <p class="zh">\(subtitleZh)</p>
        <p class="en">\(subtitleEn)</p>
      </div>
    </body>
    </html>
    """
  }
}

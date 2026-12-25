#if os(macOS)
import Foundation

// Helpers for running other programs, shared by the app and `popagent`. The directory server never runs one.

/// Drains a pipe on a background queue into a capped buffer, so a chatty child never blocks on a full pipe.
package final class BoundedPipeReader: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private let cap: Int
    private let onData: (@Sendable (Data) -> Void)?
    private var finished = false
    private var overflowed = false

    package init(cap: Int, onData: (@Sendable (Data) -> Void)? = nil) {
        self.cap = cap
        self.onData = onData
    }

    package func drain(handle: FileHandle, group: DispatchGroup) {
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { group.leave() }
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                let kept = self.lock.withLock {
                    let kept = chunk.prefix(max(0, self.cap - self.buffer.count))
                    self.buffer.append(kept)
                    if kept.count < chunk.count { self.overflowed = true }
                    return kept
                }
                if !kept.isEmpty { self.onData?(Data(kept)) }
            }
            self.lock.withLock { self.finished = true }
        }
    }

    package var data: Data { lock.withLock { buffer } }
    /// The writer closed its end.
    package var isDone: Bool { lock.withLock { finished } }
    /// More was written than `data` holds.
    package var isCut: Bool { lock.withLock { overflowed } }
}

/// Decodes UTF-8 as it arrives. A character split between two chunks waits for its other half.
package final class IncrementalUTF8Decoder: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = Data()

    package init() {}

    package func decode(_ chunk: Data) -> String {
        lock.withLock {
            pending.append(chunk)
            let count = pending.count
            guard count > 0 else { return "" }

            // Inspect up to the last 3 bytes to see if an incomplete UTF-8 multi-byte character sits at the tail
            var trailingIncomplete = 0
            let inspectStart = max(0, count - 3)
            for idx in stride(from: count - 1, through: inspectStart, by: -1) {
                let b = pending[idx]
                if b < 0x80 {
                    // ASCII byte -> everything up to and including this byte is complete
                    break
                } else if (b & 0xC0) == 0xC0 {
                    // Leading byte of a multi-byte sequence
                    let expectedLen: Int
                    if (b & 0xE0) == 0xC0 { expectedLen = 2 }
                    else if (b & 0xF0) == 0xE0 { expectedLen = 3 }
                    else if (b & 0xF8) == 0xF0 { expectedLen = 4 }
                    else { expectedLen = 1 }
                    let available = count - idx
                    if available < expectedLen {
                        trailingIncomplete = available
                    }
                    break
                }
            }

            let splitIndex = count - trailingIncomplete
            guard splitIndex > 0 else { return "" }
            let complete = pending.prefix(splitIndex)
            pending = trailingIncomplete > 0 ? Data(pending.suffix(trailingIncomplete)) : Data()
            return String(decoding: complete, as: UTF8.self)
        }
    }

    package func flush() -> String {
        lock.withLock {
            guard !pending.isEmpty else { return "" }
            let str = String(decoding: pending, as: UTF8.self)
            pending.removeAll()
            return str
        }
    }
}

extension Process {
    /// `Process` gives each program a process group of its own, which everything it starts joins.
    package var ownsGroup: Bool { processIdentifier > 0 && getpgid(processIdentifier) == processIdentifier && processIdentifier != getpgrp() }

    /// Asks the program and everything it started to end.
    package func terminateGroup() {
        guard isRunning else { return }
        let ownsGroup = ownsGroup
        terminate()
        if ownsGroup { _ = kill(-processIdentifier, SIGTERM) }
    }
}
#endif

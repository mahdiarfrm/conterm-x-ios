import Foundation

/// Why a copy ended that the machine itself refused; anything else thrown is
/// the connection, and the copy can go on over another.
enum CopyError: LocalizedError, Equatable {
    case there(String), changed
    var errorDescription: String? {
        switch self { case .there(let why): why; case .changed: "The file changed while it was being copied." }
    }
}

extension Machine {
    /// Copies a file of the machine into `part`, after what is in it already if
    /// the file there is still the one `stamp` was given for, or else from the
    /// start. `began` has its stamp now, its size and where this begins.
    func fetch(_ path: String, into part: URL, stamp: String?, began: @escaping @MainActor (String, Int64, Int64) -> Void,
               progress: @escaping @MainActor (Int64) -> Void) async throws {
        let c = try await open()
        defer { c.close() }
        try await withTaskCancellationHandler {
            let fm = FileManager.default
            try fm.createDirectory(at: part.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard fm.fileExists(atPath: part.path) || fm.createFile(atPath: part.path, contents: nil) else { throw CopyError.there("The file can't be saved here.") }
            let file = try FileHandle(forWritingTo: part)
            defer { try? file.close() }
            let have = Int64(try file.seekToEnd())
            var r = Cx.Request(op: .pipe)
            r.text = Self.reading(path, from: have, stamp: stamp)
            _ = try await c.ask(r)
            c.send(.input, Data())
            var head: Data? = Data(), got: Int64 = 0, told = ContinuousClock.now
            while let (kind, d) = try await c.next() {
                try Task.checkCancellation()
                if kind == .output {
                    var d = d
                    if var h = head {
                        // Two lines come first: the stamp, and from where.
                        h += d
                        let lines = h.split(separator: 10, maxSplits: 2, omittingEmptySubsequences: false)
                        guard lines.count == 3 else { head = h; continue }
                        head = nil
                        let now = String(decoding: lines[0], as: UTF8.self)
                        guard let size = now.split(separator: " ").first.flatMap({ Int64($0) }), let from = Int64(String(decoding: lines[1], as: UTF8.self)), from == 0 || from == have
                        else { throw CopyError.there("The file could not be read there.") }
                        if from == 0 { try file.truncate(atOffset: 0) }
                        got = from
                        d = Data(lines[2])
                        await began(now, size, from)
                    }
                    try file.write(contentsOf: d)
                    got += Int64(d.count)
                    if told.duration(to: .now) > .milliseconds(80) { told = .now; await progress(got) }
                }
                if kind == .json {
                    let r = try JSONDecoder().decode(Cx.Reply.self, from: d)
                    if r.exitCode == 3 { throw CopyError.changed }
                    guard r.ok, r.exitCode == 0, head == nil else { throw CopyError.there(r.text.flatMap { $0.isEmpty ? nil : $0 } ?? r.error ?? "The file could not be read there.") }
                    await progress(got)
                    return
                }
            }
            try Task.checkCancellation()
            throw LinkError("The connection was lost.")
        } onCancel: { c.close() }
    }

    /// Copies a file into a folder of the machine's home that is for it alone,
    /// after what came there before, and gives its path.
    func deliver(_ file: URL, as name: String, to folder: String, progress: @escaping @MainActor (Int64) -> Void) async throws -> String {
        let source = try FileHandle(forReadingFrom: file)
        defer { try? source.close() }
        let total = Int64(try source.seekToEnd())
        let c = try await open()
        defer { c.close() }
        return try await withTaskCancellationHandler {
            var r = Cx.Request(op: .pipe)
            r.text = Self.writing(name, in: folder, bytes: total)
            _ = try await c.ask(r)
            var said = Data()
            func hear() async throws -> Bool {
                guard let (kind, d) = try await c.next() else { try Task.checkCancellation(); throw LinkError("The connection was lost.") }
                if kind == .output { said += d }
                guard kind == .json else { return false }
                let r = try JSONDecoder().decode(Cx.Reply.self, from: d)
                guard r.ok, r.exitCode ?? 0 == 0 else { throw CopyError.there(r.text.flatMap { $0.isEmpty ? nil : $0 } ?? r.error ?? "The file could not be written there.") }
                return true
            }
            while !said.contains(10) { if try await hear() { throw CopyError.there("The file could not be written there.") } }
            let end = said.firstIndex(of: 10)!
            guard let from = Int64(String(decoding: said[..<end], as: UTF8.self)), 0...total ~= from else { throw CopyError.there("The file could not be written there.") }
            said = Data(said[(end + 1)...])
            try source.seek(toOffset: UInt64(from))
            var sent = from, told = ContinuousClock.now
            await progress(sent)
            while let d = try source.read(upToCount: 1 << 16), !d.isEmpty {
                try Task.checkCancellation()
                try await c.deliver(.input, d)
                sent += Int64(d.count)
                if told.duration(to: .now) > .milliseconds(80) { told = .now; await progress(sent) }
            }
            c.send(.input, Data())
            while try await !hear() {}
            await progress(sent)
            let path = String(decoding: said, as: UTF8.self).trimmingCharacters(in: .newlines)
            guard path.hasPrefix("/") else { throw LinkError("The connection was lost.") }
            return path
        } onCancel: { c.close() }
    }

    /// Nothing but a file: a pipe or a device might never end. The stamp is
    /// its size, its time and its inode. After a resumed copy it is asked for
    /// again, since a change then would join halves of two files.
    static func reading(_ path: String, from: Int64, stamp: String?) -> String {
        """
        f=\(MachineModel.quoted(path)); n=\(from)
        [ -f "$f" ] || { echo 'The file is not there any more.' >&2; exit 1; }
        if stat -c %f . > /dev/null 2>&1; then s() { stat -L -c '%s %y %i' "$f"; }; else s() { stat -L -f '%z %Fm %i' "$f"; }; fi
        a=$(s) || exit 1
        [ "$a" = \(MachineModel.quoted(stamp ?? "")) ] || n=0
        printf '%s\\n%s\\n' "$a" "$n"
        [ "$n" != 0 ] || exec cat "$f"
        tail -c +$((n + 1)) "$f" || exit 1
        [ "$a" = "$(s)" ] || exit 3
        """
    }

    /// A `cat` from before may not know yet that it was hung up on. It has the
    /// old file open; a copy of that is out of its reach, and the start of the
    /// file in any case. Prints how much there is, then takes the rest.
    static func writing(_ name: String, in folder: String, bytes: Int64) -> String {
        let n = MachineModel.quoted(name.replacingOccurrences(of: "/", with: "-"))
        return """
        d="$HOME"/\(MachineModel.quoted(folder)); mkdir -p "$d" && cd "$d" || exit 1
        p=.part.\(UUID().uuidString)
        for q in .part.*; do [ -f "$q" ] || continue; cp "$q" "$p" && rm -f "$q" || exit 1; done
        : >> "$p" || exit 1
        s=$(wc -c < "$p"); printf '%s\\n' $((s))
        cat >> "$p" || exit 1
        s=$(wc -c < "$p"); [ $((s)) -eq \(bytes) ] || { echo 'The file did not arrive whole.' >&2; exit 1; }
        mv -f "$p" ./\(n) && printf '%s\\n' "$d"/\(n)
        """
    }
}

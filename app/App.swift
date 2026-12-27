import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

/// The player's settings. 30 frames a second and 720 lines unless changed.
enum Settings {
    static let heights = [480, 540, 720, 1080]
    static let rates = [30, 60]
}

@main struct T6App: App {
    var body: some Scene { WindowGroup { Home().preferredColorScheme(.dark) } }
}

/// The player's own copy of the game in Documents/game. The app holds no game file; it only says what it finds.
struct GameFolder {
    static let sha = "ee138a4fe8d32a0edc131451377f4377041a49626153fa992db24f5420a7f15c"  // tekken6-nx README: Europe, Rev 1
    static var url: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("game") }

    static func check() -> String {
        let fm = FileManager.default
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        let names = Set(((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).map { $0.uppercased() })
        if names.isEmpty { return "ยังไม่มีไฟล์ (วางในโฟลเดอร์ game ของแอปนี้ในแอป ไฟล์)" }
        guard let xex = try? Data(contentsOf: url.appendingPathComponent("default.xex"), options: .mappedIfSafe) else { return "ไม่พบ default.xex" }
        let hash = SHA256.hash(data: xex).map { String(format: "%02x", $0) }.joined()
        guard hash == sha else { return "default.xex ไม่ใช่รุ่น Europe Rev 1" }
        let missing = (301...320).map { "DATA\($0).BIN" }.filter { !names.contains($0) }
        return missing.isEmpty ? "ครบ: Europe Rev 1" : "default.xex ถูกต้อง แต่ขาด \(missing.count) ไฟล์ DATA"
    }

    /// Copies a folder the player picked, file by file.
    static func bringIn(_ from: URL) throws {
        let open = from.startAccessingSecurityScopedResource()
        defer { if open { from.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        for f in try fm.contentsOfDirectory(at: from, includingPropertiesForKeys: nil) {
            let to = url.appendingPathComponent(f.lastPathComponent)
            if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
            try fm.copyItem(at: f, to: to)
        }
    }
}

struct Home: View {
    @AppStorage("height") private var height = 720
    @AppStorage("fps") private var fps = 30
    @StateObject private var tests = Tests()
    @State private var playing = false
    @State private var picking = false
    @State private var game = GameFolder.check()

    var body: some View {
        NavigationStack {
            Form {
                Section("ไฟล์เกมของคุณเอง") {
                    Text(game).font(.callout)
                    Button("นำเข้าโฟลเดอร์เกม") { picking = true }
                    Button("ตรวจอีกครั้ง") { game = GameFolder.check() }
                }
                Section("ภาพ") {
                    Picker("ความละเอียด", selection: $height) { ForEach(Settings.heights, id: \.self) { Text("\($0)p") } }.pickerStyle(.segmented)
                    Picker("เฟรมเรต", selection: $fps) { ForEach(Settings.rates, id: \.self) { Text("\($0) FPS") } }.pickerStyle(.segmented)
                    Button("เปิดฉากทดสอบ Metal") { playing = true }
                }
                Section("ทดสอบเครื่องนี้") {
                    Button(tests.running ? "กำลังทดสอบ" : "เริ่มทดสอบ") { tests.start() }.disabled(tests.running)
                    ForEach(tests.lines, id: \.self) { Text($0).font(.caption.monospaced()) }
                }
                Section { Text("ตัวทดสอบทางเทคนิค ยังเล่นเกมไม่ได้ ไม่มีไฟล์หรือโค้ดของเกมในแอป").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("T6 iOS PoC")
        }
        .fullScreenCover(isPresented: $playing) { PlayView(height: height, fps: fps) { playing = false }.ignoresSafeArea() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { r in
            guard case .success(let url) = r else { return }
            game = "กำลังคัดลอก"
            Task.detached {
                var text: String
                do { try GameFolder.bringIn(url); text = GameFolder.check() } catch { text = "คัดลอกไม่สำเร็จ: \(error.localizedDescription)" }
                let done = text
                await MainActor.run { game = done }
            }
        }
        .task {
            let env = ProcessInfo.processInfo.environment
            if env["T6_AUTOTEST"] != nil { tests.start() }
            if let h = env["T6_PLAY"].flatMap(Int.init) { height = h; fps = env["T6_FPS"].flatMap(Int.init) ?? 30; playing = true }
        }
    }
}

/// The three checks, each on the real code: ReXGlue's translated PowerPC, its guest memory, plume's Metal back end.
@MainActor final class Tests: ObservableObject {
    @Published var lines: [String] = []
    @Published var running = false

    nonisolated static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    func start() {
        guard !running else { return }
        running = true
        lines = []
        Task.detached(priority: .userInitiated) {
            let bundle = Bundle.main.bundlePath
            await self.add(Self.text { t6_memory_test($0, $1) }, "MEMORY")
            for h in Settings.heights {
                let w = (h * 16 / 9 + 1) & ~1
                var px = [UInt8](repeating: 0, count: w * h * 4)
                let r = Self.text { t6_render_selftest(bundle + "/shaders", Int32(h), &px, $0, $1) }
                await self.add(r, "METAL")
                if r.0 { Self.save(px, w, h) }
            }
            let p = t6_ppc_tests(bundle + "/ppc/tests.bin", bundle + "/ppc/names.txt", Self.documents.appendingPathComponent("ppc.txt").path)
            await self.add((p.run > 0 && p.failed == 0, "run \(p.run) passed \(p.passed) failed \(p.failed) known \(p.known) missing \(p.missing) in \(String(format: "%.2f", p.seconds)) s"), "PPC")
            await MainActor.run { self.running = false; self.write("DONE") }
        }
    }

    nonisolated static func text(_ call: (UnsafeMutablePointer<CChar>, Int32) -> Int32) -> (Bool, String) {
        var b = [CChar](repeating: 0, count: 512)
        let ok = call(&b, 512)
        return (ok == 1, String(cString: b))
    }
    private func add(_ r: (Bool, String), _ name: String) {
        lines.append("\(r.0 ? "PASS" : "FAIL") \(name): \(r.1)")
        write("")
    }
    private func write(_ end: String) {
        try? (lines + [end]).joined(separator: "\n").write(to: Self.documents.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
    }
    nonisolated static func save(_ px: [UInt8], _ w: Int, _ h: Int) {
        guard let d = CGDataProvider(data: Data(px) as CFData),
              let i = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: d, decode: nil,
                              shouldInterpolate: false, intent: .defaultIntent) else { return }
        try? UIImage(cgImage: i).pngData()?.write(to: documents.appendingPathComponent("frame\(h).png"))
    }
}

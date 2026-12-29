import Foundation
import Testing

@testable import TranscriptKit

/// The calls are the ones Claude made when it was asked for a mug, a lamp and a car: not one of them
/// names the file it wrote in full.
@Suite("3D models a call made and did not name in full")
struct ModelTrailTests {
    private func withFolder(_ body: (String) throws -> Void) throws {
        let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("model-trail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: path) }
        try body((path as NSString).standardizingPath)
    }

    private func write(_ path: String, _ text: String = "BLENDER", age: TimeInterval = 0) throws {
        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    }

    /// What a command made that ran from `start` until now.
    private func made(
        _ command: String, printed: String = "", in folder: String?, shell: String? = nil, since start: Date,
        tool: String = "Bash"
    ) -> [String]? {
        let input = String(
            decoding: try! JSONSerialization.data(withJSONObject: ["command": command]), as: UTF8.self)
        return MadeMedia.files(
            tool: tool, input: input, output: printed, cwd: folder, shell: shell, toolID: "t",
            from: start, to: Date())?.map(\.path)
    }

    /// Lets the clock pass the slack, so what stands already is older than the call that follows.
    private func settle() { Thread.sleep(forTimeInterval: MadeMedia.slack + 0.1) }

    @Test("Blender prints the name alone")
    func nameAlone() throws {
        try withFolder { dir in
            try write("\(dir)/mug_script.py", "bpy.ops.wm.save_as_mainfile(filepath=OUT)")
            let start = Date()
            try write("\(dir)/mug.blend")
            #expect(
                made(
                    "blender -b -P mug_script.py 2>&1 | tail -n 3; ls -la",
                    printed: "Info: Saved \"mug.blend\"\n\nBlender quit", in: dir, since: start)
                    == ["\(dir)/mug.blend"])
        }
    }

    @Test("nothing is printed, and only the script knows the name")
    func scriptKnows() throws {
        try withFolder { dir in
            try write("\(dir)/build.py", "OUT = os.path.dirname(__file__)\nsave(filepath=OUT + \"/coffee_mug.blend\")")
            let start = Date()
            try write("\(dir)/coffee_mug.blend")
            #expect(made("blender -b -P build.py >/dev/null", in: dir, since: start) == ["\(dir)/coffee_mug.blend"])
        }
    }

    @Test("the script saves to a folder of its own, far from where it runs")
    func scriptSavesElsewhere() throws {
        try withFolder { dir in
            try write("\(dir)/work/build.py", "bpy.ops.wm.save_as_mainfile(filepath=\"\(dir)/Models/lamp.blend\")")
            let start = Date()
            try write("\(dir)/Models/lamp.blend")
            #expect(
                made("cd \(dir)/work && blender -b -P build.py", in: "/", since: start)
                    == ["\(dir)/Models/lamp.blend"])
        }
    }

    @Test("a shell script runs the Python that knows the folder")
    func scriptInScript() throws {
        try withFolder { dir in
            try write("\(dir)/make.sh", "blender -b -P tools/lamp.py")
            try write("\(dir)/tools/lamp.py", "save(\"\(dir)/deep/er/lamp.glb\")")
            let start = Date()
            try write("\(dir)/deep/er/lamp.glb")
            #expect(made("./make.sh", printed: "Blender 5.1.2", in: dir, since: start) == ["\(dir)/deep/er/lamp.glb"])
        }
    }

    @Test("$PWD, a variable and a folder joined by name lead to the file")
    func variables() throws {
        try withFolder { dir in
            let start = Date()
            try write("\(dir)/table_lamp.blend")
            #expect(
                made("blender -b -P l.py -- \"$PWD/table_lamp.blend\"", in: dir, since: start)
                    == ["\(dir)/table_lamp.blend"])
            #expect(
                made("D=\(dir); cd $D && blender -b -P l.py", in: "/", since: start) == ["\(dir)/table_lamp.blend"])
        }
        try withFolder { dir in
            try write("\(dir)/car.py", "OUT = os.path.join(HERE, \"out\")\nsave(os.path.join(OUT, f\"{NAME}.blend\"))")
            let start = Date()
            try write("\(dir)/out/toy car.blend")
            #expect(made("blender -b -P car.py", in: dir, since: start) == ["\(dir)/out/toy car.blend"])
        }
    }

    @Test("a shell that moved in an earlier command is followed")
    func shellMoved() throws {
        try withFolder { dir in
            try FileManager.default.createDirectory(atPath: "\(dir)/car", withIntermediateDirectories: true)
            let moved = MadeMedia.folder(after: "{\"command\":\"mkdir -p car && cd car && ls\"}", in: dir)
            #expect(moved == "\(dir)/car")
            #expect(MadeMedia.folder(after: "{\"command\":\"ls car\"}", in: dir) == nil)
            #expect(MadeMedia.folder(after: "{\"command\":\"cd nowhere\"}", in: dir) == nil)
            let start = Date()
            try write("\(dir)/car/toy_car.blend")
            #expect(
                made("blender -b -P car.py", printed: "Saved \"toy_car.blend\"", in: dir, shell: moved, since: start)
                    == ["\(dir)/car/toy_car.blend"])
        }
    }

    @Test("a model that stood there before is not made, however it is spoken of")
    func olderStays() throws {
        try withFolder { dir in
            try write("\(dir)/old.blend")
            settle()
            let start = Date()
            #expect(made("blender -b old.blend -P look.py; ls", printed: "old.blend", in: dir, since: start) == nil)
            try write("\(dir)/new.blend")
            #expect(made("blender -b old.blend -P edit.py", printed: "old.blend", in: dir, since: start) == ["\(dir)/new.blend"])
        }
    }

    @Test("a command that has nothing to do with Blender does not list what stands around it")
    func onlyBlenderLooksAround() throws {
        try withFolder { dir in
            let start = Date()
            try write("\(dir)/somebody-elses.blend")
            #expect(made("ls -la && make", printed: "ok", in: dir, since: start) == nil)
            #expect(made("make", printed: "wrote part.stl", in: dir, since: start) == nil)
        }
    }

    @Test("a version check just before the model is made does not get it")
    func nextCallsModel() throws {
        try withFolder { dir in
            let start = Date().addingTimeInterval(-3)
            let input = "{\"command\":\"which blender; blender --version; ls\"}"
            try write("\(dir)/mug.blend")
            #expect(
                MadeMedia.files(
                    tool: "Bash", input: input, output: "Blender 5.1.2", cwd: dir, toolID: "t", from: start,
                    to: Date().addingTimeInterval(-1)) == nil)
        }
    }

    @Test("writing the script is not making the model it names, and a file tool's own file is")
    func writingTheScript() throws {
        try withFolder { dir in
            let start = Date()
            try write("\(dir)/mug.blend")
            try write("\(dir)/scene.gltf")
            func wrote(_ file: String) -> [String]? {
                let input: [String: Any] = ["file_path": file, "content": "bpy.save(\"\(dir)/mug.blend\")"]
                return MadeMedia.files(
                    tool: "Write",
                    input: String(decoding: try! JSONSerialization.data(withJSONObject: input), as: UTF8.self),
                    output: "ok", cwd: dir, toolID: "w", from: start, to: Date())?.map(\.path)
            }
            #expect(wrote("\(dir)/mug.py") == nil)
            #expect(wrote("\(dir)/scene.gltf") == ["\(dir)/scene.gltf"])
        }
    }

    @Test("Blender's own file stands for the copies exported beside it, and a picture keeps its place")
    func ownFileFirst() throws {
        try withFolder { dir in
            let start = Date()
            for name in ["pot.blend", "pot.blend1", "pot.glb", "pot.png"] { try write("\(dir)/\(name)") }
            #expect(
                made("blender -b -P pot.py -- pot.png", in: dir, since: start) == ["\(dir)/pot.png", "\(dir)/pot.blend"])
        }
    }

    @Test("a copy exported under the same name is not a second model, and one of another name is")
    func exportsOfOneModel() throws {
        try withFolder { dir in
            try write("\(dir)/mug.py", "save(D + \"/mug.blend\"); export(D + \"/mug.glb\"); export(D + \"/handle.glb\")")
            let start = Date()
            for name in ["mug.blend", "mug.glb", "handle.glb"] { try write("\(dir)/\(name)") }
            #expect(
                made("blender -b -P mug.py", in: dir, since: start) == ["\(dir)/mug.blend", "\(dir)/handle.glb"])
            #expect(
                made("blender -b -P mug.py -- \(dir)/mug.blend \(dir)/mug.glb", in: dir, since: start)
                    == ["\(dir)/mug.blend"])
        }
    }

    @Test("a tool of Blender's own is followed as a command is")
    func blendersOwnTool() throws {
        try withFolder { dir in
            let start = Date()
            try write("\(dir)/chair.blend")
            #expect(
                made("save()", printed: "saved chair.blend", in: dir, since: start, tool: "mcp__blender__execute_code")
                    == ["\(dir)/chair.blend"])
        }
    }

    @Test("a folder of thousands is followed in a few milliseconds")
    func largeFolder() throws {
        try withFolder { dir in
            for index in 0..<5_000 { FileManager.default.createFile(atPath: "\(dir)/f\(index).txt", contents: nil) }
            let start = Date()
            try write("\(dir)/mug.blend")
            let clock = ContinuousClock()
            let took = clock.measure {
                #expect(made("blender -b -P x.py", in: dir, since: start) == ["\(dir)/mug.blend"])
            }
            #expect(took < .milliseconds(250))
        }
    }
}

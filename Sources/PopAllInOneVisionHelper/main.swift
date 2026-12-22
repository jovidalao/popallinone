import Foundation
import PopAllInOneVision

// One Vision request per process, then exit: the model caches die with it instead of staying in the app.
// With argv[1] it loads the text model first and then waits: the app starts it while a stroke is still being drawn.
// Reads only argv/stdin and writes only stdout. No files, no screen capture, no TCC-protected API.
var reply: VisionHelperReply
do {
    if CommandLine.arguments.count > 1 {
        VisionHelperRunner.warmUp(try JSONDecoder().decode(VisionHelperRequest.Text.self, from: Data(CommandLine.arguments[1].utf8)))
    }
    let (request, pixels) = try VisionHelperRequest.parse(FileHandle.standardInput.readToEnd() ?? Data())
    reply = try VisionHelperRunner.run(request, pixels: pixels)
} catch {
    reply = VisionHelperReply(error: error.localizedDescription)
}
// A reply that cannot be encoded is reported as a failure, never as "nothing found" (fail closed).
var output = Data()
do {
    output = try JSONEncoder().encode(reply)
} catch {
    output = (try? JSONEncoder().encode(VisionHelperReply(error: "Unusable Vision result: \(error)"))) ?? Data()
}
FileHandle.standardOutput.write(output)

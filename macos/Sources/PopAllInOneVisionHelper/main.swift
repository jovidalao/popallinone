import Foundation
import PopAllInOneVision

// One Vision request per process, then exit: the model caches die with it instead of staying in the app.
// With argv[1] it loads the text model first and then waits: the app starts it while a stroke is still being drawn.
// Reads only argv/stdin and writes only stdout. No files, no screen capture, no TCC-protected API.
// System frameworks may print to stdout (Espresso does in virtual machines), which would corrupt the reply: keep the real
// stdout for it and send everything else to stderr.
let replyOutput = FileHandle(fileDescriptor: dup(STDOUT_FILENO), closeOnDealloc: true)
dup2(STDERR_FILENO, STDOUT_FILENO)

var reply: VisionHelperReply
do {
    if CommandLine.arguments.count > 1 {
        VisionHelperRunner.warmUp(try JSONDecoder().decode(VisionHelperRequest.Text.self, from: Data(CommandLine.arguments[1].utf8)))
    }
    let (request, pixels) = try VisionHelperRequest.parse(FileHandle.standardInput.readToEnd() ?? Data())
    reply = try VisionHelperRunner.run(request, pixels: pixels)
    // After `run`, not beside it: overlapping model compiles fail. Without tables the text is still complete.
    reply.tables = (try? await VisionHelperRunner.tables(request, pixels: pixels)) ?? []
} catch {
    reply = VisionHelperReply(error: error.localizedDescription)
}
// Unencodable reply → empty stdout → the app reports a failure (fail closed).
replyOutput.write((try? JSONEncoder().encode(reply)) ?? Data())

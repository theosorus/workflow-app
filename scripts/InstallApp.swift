import Darwin
import Foundation

// Stage and destination are siblings on the same volume. A running instance
// can finish its work with the old executable while a new launch sees the
// complete signed bundle. A failed build or swap leaves the old app intact.
let candidate = CommandLine.arguments[1]
let installed = CommandLine.arguments[2]
let files = FileManager.default
if files.fileExists(atPath: installed) {
    guard Bundle(path: installed)?.bundleIdentifier == "local.dynamic-workflow.studio",
          Bundle(path: candidate)?.bundleIdentifier == "local.dynamic-workflow.studio"
    else {
        FileHandle.standardError.write(Data("Un autre paquet occupe l’emplacement de destination.\n".utf8))
        exit(1)
    }
    if renameatx_np(AT_FDCWD, candidate, AT_FDCWD, installed, UInt32(RENAME_SWAP)) != 0 {
        perror("Installation du paquet")
        exit(1)
    }
} else {
    try files.moveItem(atPath: candidate, toPath: installed)
}

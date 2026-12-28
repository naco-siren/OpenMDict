import Foundation

/// Lets the main queue run every block queued before this call, and
/// whatever those blocks queue before the test resumes: a main-actor test
/// resumes through the main queue too. So it shows that something has
/// happened by then, not at which turn; tests assert order through what
/// their recorders saw.
@MainActor
func mainQueueTurn() async {
    await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
    }
}

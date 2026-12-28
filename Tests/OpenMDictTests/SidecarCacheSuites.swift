import Testing

/// The suites that open dictionaries run one at a time, as members of this
/// one: a new suite that opens a dictionary belongs here too.
///
/// Every reader depends on the process-wide state of `MDictSidecarCache`: the
/// directory sidecars and folded-key indexes are saved to and read from, the
/// write mode and its queue, and whether indexes are built. Suites run in
/// parallel otherwise, and all test targets share one process, so a reader one
/// suite opens while another has set its own directory would read the files
/// saved there (the fallbacks fixture's folded index, say), save its own into
/// it, or add to the queued writes and index builds the other suite counts.
@Suite(.serialized)
enum SidecarCacheSuites {}

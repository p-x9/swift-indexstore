/// Tracks how long the handles read from one record reader stay valid.
///
/// libIndexStore owns symbols in the record reader, so they become invalid once the reader is disposed.
/// Occurrences are temporaries that only live for the duration of their own callback.
final class RecordScope {
    let recordName: String?

    /// `false` once the record reader has been disposed.
    var isAlive = true

    /// Identifies the occurrence currently handed to the callback.
    var occurrenceGeneration = 0

    init(recordName: String?) {
        self.recordName = recordName
    }
}

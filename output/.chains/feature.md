✅ Feature Built - ukiyo-p/ukiyo

**Feature Built - 2026-12-25 - ukiyo-p/ukiyo**

Journal fields survive record separators

A job journal can now store a checkpoint name or a failure reason that contains a tab, a newline, or a carriage return, and read it back unchanged after a restart. Before this, any of those characters made the write fail, so that step was never recorded.

Why this matters:
The journal is what a restarted drain or copy rebuilds from. A step whose name included a tab, or a failure whose reason included a line break, could not be appended at all. The restart then had no record of work that had already started. The encoder already contained the escapes for those characters, but it rejected the characters before it could use them, so the escapes never ran.

What was built:
- crates/storage/storage-scheduler/src/lib.rs: encode_field now percent-encodes tab, newline, and carriage return, and still refuses an empty field. A percent is refused too, because the reader only understands the three separator escapes and a recorded percent would be a line the restart could not read.
- crates/storage/storage-scheduler/src/lib.rs: a round-trip test writes a checkpoint name and a failure reason that contain those separators, reopens the journal, and checks the values come back unchanged. A second test checks that an empty field and a percent are refused and that neither refusal writes a record.

How it works:
The journal stores one record per line, with tabs between the fields. A tab, a newline, or a carriage return inside a field would split that record, so those three bytes are written as %09, %0A, and %0D and turned back into the original characters on replay. The old code rejected those bytes first and then tried to encode them, which meant the encoding was dead. Empty stays refused because the reader treats an empty field as a broken record. A percent stays refused for the same reason: the reader accepts only those three escapes, and writing a percent would store a line the next open would reject.

What's next:
A name that needs a literal percent still cannot be recorded. Teaching the reader the %25 escape, and then allowing a percent through the writer, is the follow-up. It is a format change and belongs in its own change.

PR: https://github.com/ukiyo-p/ukiyo/pull/80

🔗 https://github.com/ukiyo-p/ukiyo/pull/80
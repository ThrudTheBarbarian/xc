#!/bin/sh
# run_gtk_textlinks.sh -- links in a read-only native GtkTextView, on the Linux host (run_gtk_linux.sh):
# a click on one reaches the delegate, a click on plain text or a selection does not.
exec sh "$(cd "$(dirname "$0")" && pwd)/run_gtk_linux.sh" test_gtk_textlinks

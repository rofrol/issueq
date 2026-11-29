issueq: should a written item need an empty line after its title?

Question: should `add`, `edit`, `finish`, `decide` and `check` refuse an item text whose second line is not empty?
Options: refuse it, as Rule 5's item shape says | keep checking only the title

Item cka7bd said the item file's shape is a short first line, an empty line, then the body, and described the check as the first line's limit and the "title missing" refusal of a long single-line file. It delivered those two only. At commit 8d2817b `checkedTitle` (`Issueq/Format.lean`) accepts `Title\nBody\n`.

Refusing it would also report existing items without the empty line; they were not counted in this run.

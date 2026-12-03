## Decisions

Use the terminal's alternate screen for interactive use when both standard input and output are terminals. Restore terminal mode when the user exits. Keep the established help output for redirected startup. Place projects and files on the left, the Harpy mark and composer in the middle, and a Git and local SQLite inspector on the right. Keep the workspace, branch, version, and keyboard help in the footer. Show one selected view when the terminal is too narrow for three panels.

The composer stores a local draft and accepts workspace commands. Git inspection is local and read-only, and SQLite inspection reads schema and migration metadata only. Git and file previews are bounded and rendered as text. The terminal shell leaves agent execution to the harness changes.

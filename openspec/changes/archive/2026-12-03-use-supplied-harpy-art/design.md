## Decisions

Use `ascii-art.txt` as the source and preserve its drawing characters and internal alignment. Trim the empty outer rows and right padding before embedding the original. Embed a compact rendering derived by averaging the character densities in three-by-three cells. Measure both height and width, leaving room for the wordmark and help hint and one spare column to avoid terminal auto-wrap. When neither drawing fits, render the short wordmark. Keep the full usage text available through the help command and retain the existing redirected startup output.

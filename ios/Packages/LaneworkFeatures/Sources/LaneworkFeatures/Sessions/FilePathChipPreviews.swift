#if DEBUG
    import LaneworkDesign
    import SwiftUI

    /// An assistant bubble with file chips: short, long, between words, and plain code that stays plain.
    private struct FileChipPreview: View {
        private let text = """
            Saved the plan to `.agents/artifacts/2026-12-21-plan.md`, then opened `Package.swift` and \
            `ios/Packages/LaneworkFeatures/Sources/LaneworkFeatures/Sessions/MarkdownTheme.swift:42:7` \
            and `docs/`. Settings sit in `config/app.json`; the logo is `Assets/logo.png`.

            Đã lưu kế hoạch vào `docs/architecture.md`, rồi sửa `ios/project.yml` và `Sources/App.swift`.

            One per language: `a.md` `a.swift` `a.js` `a.ts` `a.py` `a.rb` `a.go` `a.rs` `a.java` \
            `a.kt` `a.c` `a.cpp` `a.cs` `a.php` `a.sh` `a.html` `a.css` `a.json` `a.yaml` `a.toml` \
            `a.xml` `a.sql` `a.lua` `a.txt`, an image `a/b.png`, a folder `src/` and `a/b.xyz`.

            Plain code stays as it was: `viewModel.state`, `a/b`, `1.5` and `https://example.com/a.md`.

            ```
            `not/a/chip.md` inside a block
            ```
            """

        var body: some View {
            AgentText(text: text)
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.canvas)
        }
    }

    #Preview("File chips, light") { FileChipPreview().preferredColorScheme(.light) }
    #Preview("File chips, dark") { FileChipPreview().preferredColorScheme(.dark) }
    #Preview("File chips, large type") {
        FileChipPreview().preferredColorScheme(.light).dynamicTypeSize(.accessibility2)
    }
#endif

# Assets

## Agent brand icons

The chat header and the details screen show each agent's brand mark in its original colours. The
Swift side is `AgentIcon` in `LaneworkDesign`; the images live in
`ios/Packages/LaneworkDesign/Sources/LaneworkDesign/Resources/AgentIcons.xcassets` as vector image sets
(preserve vector data, original rendering, no template tint). An agent without an icon keeps the
lettered circle. Each mark sits on a soft light round tile so near-black logos stay readable in dark mode.

| Asset | Agent key | thesvg icon (variant `default`) | Notes |
| --- | --- | --- | --- |
| `agent-claude` | `claude`, `claude-code` | `claude` | CC0 in the registry |
| `agent-opencode` | `opencode` | `opencode` | `currentColor` replaced by `#211E1E` |
| `agent-antigravity` | `antigravity` | `antigravity-google` | the source has no clip, so the artwork is clipped to its own outline |
| `agent-codex` | `codex` | `codex` | registry licence "brand-use" |

- **Source:** [thesvg](https://github.com/glincker/thesvg), `https://thesvg.org/icons/<name>/default.svg`;
  the registry is `https://thesvg.org/api/registry.json`.
- **Licence:** thesvg's code is MIT. The logos belong to their owners and are used only to identify
  the agent. No attribution file is required.
- **Adding one:** download the SVG into `.agents/scratch/`, check it has no scripts, external
  references or embedded images, replace `currentColor`, then add an image set and a case in `AgentStyle`.
- The app has no about or credits screen yet, so thesvg is credited here only.

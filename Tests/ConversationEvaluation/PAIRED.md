# Paired English wording study

The frozen pack covers nine tasks in four [writing styles](REGISTER.md), with 36 sessions and 44 turns. Within each task, the starting scene and strict expected outcome for each turn stay the same. One synthetic author drafted the items and assigned the styles without seeing model results. Before freezing, the author checked the supported actions in source and revised cases that assumed unavailable interactions. The runner rejects repeated turns within this pack or against the original English pack after normalizing case, spacing and terminal punctuation.

Run the offline checks from the repository root.

```sh
python3 -B Tests/ConversationEvaluation/paired.py --check
python3 -B -m unittest discover -s Tests/ConversationEvaluation -p test_paired.py -v
```

For a first attempt, follow the [Mac setup and isolation protocol](README.md#protocol) and supply a new report path.

```sh
app="$(swift build --show-bin-path)/Rill"
output="$(mktemp -d)"
python3 -B Tests/ConversationEvaluation/paired.py --app "$app" --out "$output/paired.json"
```

The runner orders sessions by a digest of each ID. The preview receives only the scene and turns. Reports keep scalar host observations and grades, omitting user and model text. Preserve incomplete attempts. A session matches only if all its turns match. In `attempts[0].summary`, `byStyle` counts sessions out of nine per style. `allFourStyles` counts tasks out of nine, requiring all four sessions to match. Any missing turn makes its task unobserved. All denominators include unobserved cases.

The examples share tasks, an author and a small fixture. Wording also varies within each style. The scores and inherited session interval are descriptive only. They cannot isolate a causal effect of style, measure real-user performance, verify the accuracy of prose or establish that an approved operation would succeed. After first use, treat the pack as regression coverage.

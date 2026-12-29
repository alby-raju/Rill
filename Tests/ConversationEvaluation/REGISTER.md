# English writing styles, version 1

`register-v1.csv` assigns one label to each synthetic session in `en-v1.jsonl`. A single annotator reviewed the user messages with row numbers only, then restored IDs. Labels describe wording. They say nothing about a writer’s fluency or background.

## Rubric

Read all messages in order. Use the first applicable row across the session. A short imperative counts as a clause. Ignore capitalization, final punctuation, politeness, standard technical abbreviations, paths and other literal values.

| Style | Observable criterion | Sessions |
| --- | --- | ---: |
| fragmentary | A standalone request, scope, constraint or correction lacks a main clause, or a statement drops its required subject. Include isolated parameter lists. | 31 |
| shorthand | The clause is recognizable but contains a chat abbreviation, conspicuous misspelling or contraction missing its apostrophe. | 29 |
| conversational | A contraction, colloquial idiom, explicit spoken aside, fronted topic or conversational marker of acknowledgment, hesitation or correction. Possessives do not count as contractions. | 76 |
| complete | Other recognizable statements, questions and commands, including terse technical instructions. | 194 |
| unclear | Too little English to classify. Ambiguous intent alone does not qualify. | 0 |

## Reproduction and limits

Extract each `messages` array in file order, keeping only its row number. Apply the rubric before viewing other fields, existing labels or outcomes. Restore each row’s `id`, then check that the CSV has exactly the 330 unique source IDs in order. Join by `id` only for analysis. Keep labels out of prompts and scoring.

Borderline cases include E009, E041, E054 and E257, where a separate fragment takes precedence over a complete clause. E150 and E159 retain a verb despite compact technical wording. E211 contains an elliptical question. E330 fronts the topic within a command.

This is a manual classification without a second rater. A session label cannot identify which turn caused a failure. Compare similar tasks and session lengths where possible. Report denominators and separate input validation from model behavior. The synthetic mix cannot estimate real-world prevalence.

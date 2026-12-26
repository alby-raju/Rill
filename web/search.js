// Run arbitrary user expressions outside the UI. The caller terminates stalled workers.
self.onmessage = ({ data }) => {
    try {
        const { source, text, regex, matchCase, replacement, replace, start } =
            data;
        const re = new RegExp(source, "g" + (matchCase ? "" : "i"));
        if (!replace) {
            re.lastIndex = start;
            const match = re.exec(text) || re.exec(text);
            if (!match) throw Error("No matches");
            self.postMessage({
                start: match.index,
                end: match.index + match[0].length,
            });
            return;
        }
        const limit = 8 * 1024 * 1024;
        let result = "",
            i = 0,
            count = 0;
        const append = (chunk) => {
            if (result.length + chunk.length > limit)
                throw Error("Replacement exceeds 8 MiB");
            result += chunk;
        };
        for (const m of text.matchAll(re)) {
            if (++count > 100000) throw Error("More than 100,000 matches");
            append(text.slice(i, m.index));
            i = m.index + m[0].length;
            if (!regex) {
                append(replacement);
                continue;
            }
            let cursor = 0;
            for (const token of replacement.matchAll(
                /\$(\$|&|\d{1,2}|<[^>]+>)/g,
            )) {
                append(replacement.slice(cursor, token.index));
                cursor = token.index + token[0].length;
                const name = token[1];
                if (name === "$") append("$");
                else if (name === "&") append(m[0]);
                else if (name.startsWith("<"))
                    append(m.groups?.[name.slice(1, -1)] ?? "");
                else
                    append(
                        Number(name) < m.length
                            ? m[Number(name)] || ""
                            : token[0],
                    );
            }
            append(replacement.slice(cursor));
        }
        append(text.slice(i));
        self.postMessage({ result });
    } catch (error) {
        self.postMessage({ error: error.message });
    }
};

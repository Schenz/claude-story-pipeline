"""Print relative .md links that don't resolve, one per line, for the Markdown files given as arguments."""
import os
import re
import sys

for path in sys.argv[1:]:
    if not path.endswith(".md") or not os.path.isfile(path):
        continue
    text = open(path, encoding="utf-8").read()
    for target in sorted(set(re.findall(r"\]\(([^)#:\s]+\.md)", text))):
        if not os.path.isfile(os.path.join(os.path.dirname(path), target)):
            print(f"{path} -> {target}")

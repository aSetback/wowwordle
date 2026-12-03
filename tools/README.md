# Rebuilding the word lists

`GuildWordle/Words.lua` is generated. You only need this if you want to change the words.
**Changing the answer list changes which word falls on which day**, so everyone in the
guild needs the new version at the same time.

```bash
# 1. Download the source lists
mkdir -p /tmp/wl && cd /tmp/wl
npm pack word-list@4.1.0 an-array-of-english-words@2.0.0
for f in *.tgz; do mkdir -p "${f%.tgz}"; tar xzf "$f" -C "${f%.tgz}"; done

# 2. Python dependencies + WordNet data
python3 -m venv .venv && .venv/bin/pip install wordfreq better_profanity nltk
NLTK_DATA=/tmp/wl/nltk .venv/bin/python -c "import nltk; nltk.download('wordnet', download_dir='/tmp/wl/nltk')"

# 3. Generate (from the repo root)
NLTK_DATA=/tmp/wl/nltk /tmp/wl/.venv/bin/python tools/build_words.py /tmp/wl GuildWordle/Words.lua
```

To keep a specific word out of the answers, add it to `BLOCK` in `build_words.py`; to force a
common word in, add it to `ALLOW`.

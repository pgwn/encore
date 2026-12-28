# Encore Sans

The subtitle font for the "Encore Sans" style, in `Resources/Fonts`. It's Inter (SIL Open Font
License 1.1, no reserved font name) made static and reshaped by `build.py`:

- Regular at weight 640 and Bold at 860 (stems as thick for their height as Netflix Sans Medium's and Black's), optical size 20, no extra tracking, and 1.33 em vertical metrics (so libass draws it at full size)
- its own t, f, y and g (`letters.py`): a flat-topped t, an f with a crossbar on both sides, a y with a
  straight tail, and a g with a rounder tail. In italics they're the upright ones slanted
- renamed Encore Sans (Regular, Italic, Bold, Bold Italic)

To rebuild, put Inter's variable fonts (`Inter.ttf` and `Inter-Italic.ttf` from
github.com/google/fonts, `ofl/inter`) in a folder, then:

```bash
python3 -m venv /tmp/fontenv && /tmp/fontenv/bin/pip install fonttools
/tmp/fontenv/bin/python scripts/encore-sans/build.py <inter-folder> Resources/Fonts
```

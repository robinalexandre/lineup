# Documents, PDFs and pictures

| | |
|---|---|
| **What it does** | Makes files and hands them to you: a letter as a PDF, a form filled, pages taken out of a PDF, several documents in a zip, a diagram, an animation; with a key of your own, pictures and clips from an image model, and calculations in a sandbox. |
| **What you need** | Nothing with Docker (the `documents` extra and Pango are in the image). Without Docker, Pango for the PDFs written from HTML. A Google or OpenAI key, or a ChatGPT plan, for generated pictures; Anthropic's API for the code sandbox. |
| **Settings** | `DOCUMENTS_ENABLED`, `PAPER_SIZE`, `PDF_FONT_DIR`, `GENERATION_*`, `CODE_EXECUTION_ENABLED`; the wizard's `documents` item. All of them: [settings.md](settings.md#files-and-documents). |
| **Check it works** | `create_pdf` is in the startup log's tools; ask "write me a one-line test letter as a PDF" and download it from the reply's `files`. |
| **Verified** | The PDFs written from HTML (WeasyPrint) are used daily in a private deployment of this code; from this repository, the test suite lays real PDFs out when Pango is there. Not run against the real service yet, an OpenAI-compatible image server (`GENERATION_OPENAI_BASE_URL`) and the pictures made on a ChatGPT plan (`GENERATION_CHATGPT_ENABLED`) included: the test suite only, against simulated services. A drive's folder was zipped and saved back through a real rclone on a local folder, not yet from an online drive; no zip was opened on a Mac or on Windows yet. |

The agent can make files and hand them to you: a letter as a PDF, a form filled in, a few
pages taken out of a long PDF, a diagram, a short animation. With a key of your own it can
also ask an image model for a picture or a clip, and run calculations in a sandbox.

| What | Tools | On when | Leaves your machine |
|---|---|---|---|
| The conversation's files | `list_saved_files`, `read_saved_file` | `DOCUMENTS_ENABLED` (default) | no |
| PDF pages | `copy_pdf_pages` | same | no |
| Zip files | `create_zip` | same; folders of a drive when [drives](drives.md) are set up | no |
| PDFs it writes | `create_pdf` | `DOCUMENTS_ENABLED`, with the `documents` extra | no |
| PDF forms | `read_pdf_layout`, `fill_pdf` | same | no |
| Drawings and animations | `draw_image`, `make_animation` | same | no |
| Exercise photos | `find_exercise_photos`, `save_exercise_photos` | `EXERCISE_PHOTOS_ENABLED=true` | a download from GitHub |
| Generated pictures and clips | `generate_image`, `generate_video` | a `GENERATION_*` key, or a ChatGPT plan | the prompt and the pictures you name, to Google or OpenAI |
| Calculations and charts | `run_code` | `CODE_EXECUTION_ENABLED=true`, Anthropic only | the task and the files you name, to Anthropic |

A file made by the agent comes back in the `files` list of the `/v1/ask` reply, to download
from `GET /v1/files/{name}`. In a chat (`"display": "chat"`) the files you sent and
those the agent made are kept `FILES_KEEP_DAYS` (30) days and outlive the conversation
itself, so "the form I sent yesterday" still works; a spoken conversation keeps them in
memory for its few minutes only. See [memory.md](memory.md).

## Installing

The Docker image has everything for the first six rows: the `documents` extra, Pango
and the DejaVu fonts. Without Docker:

```bash
pip install ".[documents]"          # WeasyPrint, fpdf2, pdfminer.six, resvg-py
pip install ".[documents,video]"    # also MP4 animations (PyAV, some 40 MB)
```

WeasyPrint, which lays the PDFs out, needs Pango on the system: `apt install
libpango-1.0-0 libpangoft2-1.0-0` on Debian and Ubuntu, `brew install pango` on a Mac
(see [WeasyPrint's installation page](https://doc.courtbouillon.org/weasyprint/stable/first_steps.html)
for the others). Without the extra the agent starts as usual and those tools are simply
not there (listing, opening, copying pages and making zips need nothing more than the
agent itself); without Pango only `create_pdf` is missing, and the startup log says why.
Without `video`, animations are GIFs. To change what the image holds:

```bash
scripts/dc build --build-arg EXTRAS=documents,video      # MP4 animations
scripts/dc build --build-arg EXTRAS= --build-arg FONT_PACKAGES=   # none of it
```

`DOCUMENTS_ENABLED=false` turns the local tools off whatever is installed.

## PDFs the agent writes

"Write a letter to my landlord about the leak, as a PDF." The model writes HTML and CSS
and [WeasyPrint](https://weasyprint.org) lays it out the way a browser prints a page:
flexbox, grid, tables, inline SVG for a chart, `@page` for margins, headers and footers.
A neutral house style applies under the document's own CSS (`tools/document.css`): page
numbers from the second page with the first heading beside them, tables with a header
band, and ready-made classes the model is told about (a label above the title, key
figures in a row, callouts, badges, columns, a letter's blocks). Images already in the
conversation show by their file name. Nothing else loads: no web address, style sheet,
web font or file of the server reaches the renderer, and what the document asked for in
vain is listed back to the model (`not_shown`). A PDF is at most 60 pages.

- **Paper**: `PAPER_SIZE` is `a4`, `letter` or `auto`. `auto` picks US Letter when
  `HOME_COUNTRY` is a country where it is the usual paper (the United States, Canada,
  Mexico, the Philippines and some of Latin America), A4 everywhere else. A document's
  own `@page { size: ... }` wins.
- **Layout, dates, addresses**: the code has no template. The model is told the language
  (`LANGUAGE`) and the country (`HOME_COUNTRY`) and lays a letter out the way it is done
  there: where the sender and the recipient go, how the date and the amounts are
  written, the usual closing. The letter's classes are plain blocks it places itself.
  Ask for another convention in your request when you need one ("in German, for a
  German office").
- **Fonts**: the family of `PDF_FONT_DIR` comes first (DejaVu Sans by default, which
  covers Latin with accents, Greek, Cyrillic and currency signs), then Inter or Noto Sans
  when the system has them, then any font of the system for a character the others
  lack. Pango shapes right-to-left and complex scripts. For another script, put a
  `Regular` and a `Bold` file of one family (`.ttf` or `.otf`, e.g.
  `NotoSansArabic-Regular.ttf` and `NotoSansArabic-Bold.ttf`) in a folder and set
  `PDF_FONT_DIR` to it; in Docker, mount the folder. Forms and drawings use the same
  files; with none at all, a filled form falls back to Helvetica (Latin-1 only) and a
  drawing's text is not drawn.
- The agent does not write an invoice or a receipt in a vendor's place; every PDF it
  writes says so in its metadata, so it is never taken for a vendor's later.

## PDF forms

Send a form and ask the agent to fill it. A PDF with real form fields gets them filled.
Most official forms are "paper" PDFs with dotted lines and boxes: the agent reads where
the text, the blanks and the boxes sit, writes over the pages, looks at the result and
corrects it before handing it over. The original is never changed. It leaves blank what
it doesn't know, never signs, and tells you what is left. Forms of more than 20 pages
are refused: ask for the pages you need first.

## Pages

"Send me only page 2", "merge these three PDFs": a new PDF is made from the pages you
want, in the order you want, up to 200 pages. A PDF protected by a password it would have
to type is refused.

## Zip files

"Put my ID, the payslips and the lease in a zip for the agency", "zip the Rental folder of
my drive": `create_zip` makes one file of several, under the name you choose. It takes files
of the conversation, by name, and whole folders of your [drives](drives.md), subfolders
included, each under its own name in the zip. The zip is kept like any file the agent
made: it can be sent in the chat, attached to an email draft or saved to a drive.

- **Names**: accents are written so that Macs and Windows both show them, and a character
  Windows refuses (`:`, `?`...) becomes `_`. Two files of the same name both go in, the
  second with a number (`Quote_2.pdf`).
- **Size**: 200 files and 50 MB at most, counted before compression. Past that nothing is
  made, and the agent says how big it is and which files weigh the most. A folder is
  measured before anything is downloaded.
- **By email**: mailboxes take emails of 20 to 25 MB and a file grows by a third in one, so
  the agent warns you when a zip is over 14 MB.

## Drawings, animations and exercise photos

When a picture says it better, the agent writes SVG and the server renders it to PNG: a
plan, a schedule, a chart, a position. An SVG can load nothing from outside; it may only
show images already in the conversation. Several frames make an animation: an MP4 with
the `video` extra, a GIF without.

`EXERCISE_PHOTOS_ENABLED=true` adds a bank of some 870 gym and home exercises with a photo
of their start and end positions
([free-exercise-db](https://github.com/yuhonas/free-exercise-db), public domain), read
from GitHub at a pinned version. The bank is in English; the photos are kept under the
name you use.

## Generated pictures and clips

A language model writes no pictures. For a photo-like image or a real video clip the
agent calls an image model, on an account of yours:

| Provider | Setting | Pictures | Clips |
|---|---|---|---|
| Google (a key from [AI Studio](https://aistudio.google.com/apikey)) | `GENERATION_GEMINI_API_KEY` | Gemini's image model | Veo |
| OpenAI (a key from [platform.openai.com](https://platform.openai.com/api-keys)) | `GENERATION_OPENAI_API_KEY` | gpt-image | Sora |
| A server that speaks OpenAI's images API, yours or hosted | `GENERATION_OPENAI_BASE_URL` (a key only if it wants one) | its model | set `GENERATION_OPENAI_VIDEO_MODEL=off` |
| Your ChatGPT plan, with no key (Plus, Pro, Business, Edu or Enterprise; not Free) | `GENERATION_CHATGPT_ENABLED=true` | Codex's image generation (gpt-image) | none |

One is enough. With both, the model can pick; `GENERATION_DEFAULT_PROVIDER` says which
one otherwise. The model names are settings (`GENERATION_GEMINI_IMAGE_MODEL`...), since
providers rename them often; a model set to `off` removes that kind for that provider.
These keys are separate from `LLM_API_KEY`, even when the provider is the same, so that
nothing is billed without you asking for it. Each is billed per picture or per second of
video on that provider's account: check their price list.

On a ChatGPT plan nothing is billed per picture: Codex, OpenAI's agent, makes it with the
image generation the plan includes, and each picture counts in the plan's usage limits
(OpenAI says three to five times a turn without a picture). It works whatever model answers
in the chat, Claude included, and is used first when it is on. In the apps it is a switch
of this feature's sheet (Settings › Features, on iPhone, iPad, Mac and the web), beside the
keys and with no key to type: the sheet says whether the server is signed in to ChatGPT and
signs it in with a code when it is not. Without the apps, the first picture asked for
gives you the address and the code, once. When the plan has reached its limit or is not
signed in, the assistant tells you so and makes nothing: a key set
beside it is only used when you ask for it, in a message of yours. To retouch a portrait,
send it and ask for one small change at a time: each step starts from the last version.
[chatgpt-subscription.md](chatgpt-subscription.md#pictures-on-the-plan) says what Codex
may do in that run, and what was checked.

What goes out: the prompt, and the pictures you name as a reference. The prompt is
checked like a web search query (it may not repeat a number, an address or a run of words
from what the request read); only pictures you sent or the agent made can go along, never
one that came from a mailbox or a web page; and a request makes at most
`GENERATION_MAX_IMAGES` pictures and `GENERATION_MAX_VIDEOS` clips.

## Calculations and charts

`CODE_EXECUTION_ENABLED=true` gives the agent `run_code`: a loan's monthly payments, a
budget, a table totalled from a CSV you sent, a chart. The Python runs in the model
provider's sandbox, never on your machine, and sees only the task and the files named.

This needs a code execution tool and a file store on the provider's side, which only
Anthropic's API is wired for: with any other `LLM_PROVIDER`, or a plan alone, the setting
does nothing, and the agent says so when you ask what it can do. It is billed on the same key
as the model. A run on a file written by someone else taints the request like reading it.

Reading the files you send needs nothing of the kind, whatever the model: Anthropic's API
takes a PDF itself, and the others get its text and, for pages without any (a scan), their
pictures: 300 pages and 20 pictures at most, less where the provider takes fewer. A model that
doesn't see pictures reads the text only.

## What it may and may not do

- Reading a kept file or a form taints the request, like an email: nothing acts on the
  home or leaves it afterwards without your go.
- Zipping a drive's folder counts as reading it, so saving that zip to a drive waits for
  your go. A zip of others' files counts as theirs when it is listed or opened later.
- The PDF and SVG renderers load nothing: no address, no path on the server.
- Originals are never changed; a filled form or a copy is a new file.
- It never signs for you, and never writes a vendor's invoice or receipt.

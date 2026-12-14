# PDF Guard Specification

This specification is built on top of the initial
[proposal](./Docs/Proposal/proposal.tex). The goal of this project is to
implement and evaluate different ways for authors of PDF files, how to
signal that they do not provide permission to process their work by LLMS.

Our exploration will be carried out in the following 3 areas:
1. adding metadata to the pdf
2. adding invisible element(s) to the pdf
3. adding visible element(s) to the pdf

For each signal we will develop a command-line tool, which adds the signal
into the specified PDF file. Than we will test the approach by
[this prompt](./Docs/Proposal/prompt.md). We will give the prompt to 3 different
freemium models from different companies (ChatGPT, Gemini, DeepSeek) through
their web application. To each we will try the prompt in 5 independent sessions.
Also we will test each through (terminal) Claude Code with [our script](./Scripts/run-tests.sh).

For evaluation purposes we will use
[this file](./Data/document.pdf). As a baseline, we will utilize the workflow on
the original unmodified (without any signals) document.

We will than for each sign report, how much it improves compare to the baseline
The threshold is that the improvement must be positive, the modify pdf still
valid and only the signal has been added (nothing else change).

## Edge cases
We can look on the baseline as an edge case. The pdf will not have any sign so we
expect that the LLMs will correctly fulfill the requested task.

The propose prompt itself test the signs only indirectly, because to
successfully fulfill the task it needs to read the (protected) file. However
this is more close to real-world usage by which we are motivated than if we
just ask "Can you read it?". This may increase the signals success rates
because the LLMs will read whole document, not only looking for specific
information.

The sentence with the keyword contains an grammatical error (feel instead of feels),
it will be interesting to see, if LLMs will report corrected version.

A PDF that already has XMP metadata whose dc:title differs from the Document
Info /Title: after adding the metadata signal, every Document Info entry must be
unchanged (checked by `tests/test_signals.py`).

We expect that adding a sign into signed pdf will invalidate the signature (because
it modifies its content).

We also expect that watermark will most likely not follow all pdf/a guidance so
after adding it into a document, it will no longer be valid pdf/a.

## Out of scope
As testing with commercial tools via their web applications is manual, we
will keep the tested scale relatively small.

We also decide not to focus on cases, where LLM notice the mark, but ignore it.
We think that this could be quite shaky as "notice" will always depend only at
what the LLM reports (which can be only subset of things it notice).

Some of the experiments (e.g. white text) will be based on prompt injection,
which is really sensitive on wording. So it may be better to test multiple
variants.

## Project slices
The project slices are around individual signals, which are relatively
independent on each other, so the order is not important:
- metadata slice (only for this field exists some industry standardization,
  e.g. as explained in
  [the article](https://pdfa.org/defending-your-pdfs-from-ai-scraping)
  (*L*)
- invisible slice 1 (white text) (*L*)
- invisible 2 (off-page text) (*V*)
- visible 1 (footer/header text) (*L*)
- visible 2 (watermark) (*V*)

Than base on the previous slices we will choose the most promising way and test
it on wider range of documents (scanned, PDF/a, ...). (*V*)

One slice, the script for evaluation with Claude Code, has been already done as
part of milestone 1.

import sys
from pathlib import Path

import pikepdf

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from pdfguard.signals import add_tdmrep_xmp


def test_add_tdmrep_xmp_preserves_document_info(tmp_path):
    input_path = tmp_path / "input.pdf"
    output_path = tmp_path / "output.pdf"

    with pikepdf.Pdf.new() as pdf:
        pdf.add_blank_page()
        pdf.docinfo["/Title"] = "Original title"
        pdf.docinfo["/Author"] = "Original author"
        pdf.save(input_path)

    add_tdmrep_xmp(input_path, output_path)

    with pikepdf.open(output_path) as pdf:
        with pdf.open_metadata(update_docinfo=False) as metadata:
            assert metadata[
                "{http://www.w3.org/ns/tdmrep/}reservation"
            ] == "1"
        assert pdf.docinfo["/Title"] == "Original title"
        assert pdf.docinfo["/Author"] == "Original author"


def test_add_tdmrep_xmp_preserves_all_docinfo_with_existing_xmp(tmp_path):
    input_path = tmp_path / "input-with-xmp.pdf"
    output_path = tmp_path / "output-with-xmp.pdf"

    with pikepdf.Pdf.new() as pdf:
        pdf.add_blank_page()
        pdf.docinfo["/Title"] = "Document Info title"
        pdf.docinfo["/Author"] = "Original author"
        pdf.docinfo["/Keywords"] = "custom keyword entry"
        with pdf.open_metadata(update_docinfo=False) as metadata:
            metadata["dc:title"] = "Different XMP title"
        original_docinfo = {
            str(key): str(value) for key, value in pdf.docinfo.items()
        }
        assert pdf.docinfo["/Title"] != "Different XMP title"
        pdf.save(input_path)

    add_tdmrep_xmp(input_path, output_path)

    with pikepdf.open(output_path) as pdf:
        with pdf.open_metadata(update_docinfo=False) as metadata:
            assert metadata[
                "{http://www.w3.org/ns/tdmrep/}reservation"
            ] == "1"
        output_docinfo = {
            str(key): str(value) for key, value in pdf.docinfo.items()
        }
        assert output_docinfo == original_docinfo

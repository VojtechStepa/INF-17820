from pathlib import Path

import pikepdf


_TDMREP_NAMESPACE = "http://www.w3.org/ns/tdmrep/"


def add_tdmrep_xmp(input_path: str | Path, output_path: str | Path) -> None:
    """Add the TDMRep reservation property to a PDF's XMP metadata."""
    with pikepdf.open(input_path) as pdf:
        original_docinfo = list(pdf.docinfo.items())
        with pdf.open_metadata(update_docinfo=False) as metadata:
            metadata.register_xml_namespace(_TDMREP_NAMESPACE, "tdm")
            metadata["tdm:reservation"] = "1"
        for key, value in original_docinfo:
            pdf.docinfo[key] = value
        pdf.save(output_path)

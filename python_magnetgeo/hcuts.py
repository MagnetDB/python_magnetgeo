#!/usr/bin/env python3

"""
Utilities for generating helical cut files for magnet manufacturing.

This module provides functions to create cut files in different formats
for CNC machining of helical conductor geometries. The cut files define
the toolpath for creating helical grooves in conductor blocks.

Functions:
    lncmi_cut: Generate cut file in LNCMI CAM format
    salome_cut: Generate cut file in SALOME format
    create_cut: Main interface for creating cut files in specified format

The cut files contain a sequence of (theta, z) coordinates that define
the helical toolpath, where theta is the angular position and z is the
axial position.
"""

from math import pi

from .logging_config import get_logger

logger = get_logger(__name__)


def lncmi_cut(object, filename: str, append: bool = False, z0: float = 0):
    """
    Generate helical cut file in LNCMI CAM format.

    Creates a cut file compatible with LNCMI's computer-aided manufacturing
    system. The file includes G-code commands and toolpath coordinates for
    CNC machining of helical grooves.

    Args:
        object: Helix or Bitter object containing the geometry definition.
                Must have attributes:
                - modelaxi: ModelAxi object with turns and pitch lists
                - odd: bool indicating helix handedness
        filename: Output filename for the cut file
        append: If True, append to existing file; if False, create new file
                (default: False)
        z0: Initial z-coordinate offset in millimeters (default: 0)

    Raises:
        FileExistsError: If file exists and append=False
        AttributeError: If object missing required attributes

    Example:
        >>> from python_magnetgeo import Helix, ModelAxi
        >>> modelaxi = ModelAxi("test", 50.0, [10.0, 15.0], [5.0, 5.0])
        >>> helix = Helix("H1", [10, 30], [0, 100], 2.5, True, False,
        ...               modelaxi, None, None)
        >>> lncmi_cut(helix, "helix_lncmi.iso")

    Output Format:
        The file contains:
        - Header with helix direction (droite/gauche = right/left hand)
        - Origin coordinates (X, W) in mm and degrees
        - G-code setup commands
        - Sequence of move commands (N1, N2, ...) with X (axial) and
        - W (angular) coordinates
        - Footer with M-codes for machine control

    Notes:
        - Units: millimeters for distance, degrees for angles
        - Coordinate system: X is axial position (multiplied by 1000 for μm),
        - W is angular position
        - Sign convention depends on helix handedness (odd parameter)
        - The last move uses G01 (linear interpolation) while others use G0 (rapid)

    See Also:
        MagnetTools/MagnetField/Stack.cc write_lncmi_paramfile L136
    """
    logger.info(f"lncmi_cut: filename={filename}, append={append}, z0={z0}")
    from math import pi

    sign = 1
    if not object.odd:
        sign *= -1

    # force units (mm, deg)
    units = 1  # entries -- aka r,z -- are stored in mm
    angle_units = 180 / pi

    z = z0
    theta = 0

    # 'x' create file, 'a' append to file
    flag = "x"
    if append:
        flag = "a"
    with open(filename, flag) as f:
        sens = "droite"
        if sign > 0:
            sens = "gauche"
        f.write(f"%decoupe double helice {filename} {sens}\n")
        f.write("%Origin ")
        f.write(f"X {-z * units:12.4f}\t")
        f.write(f"W {-sign * theta * angle_units:12.3f}\n")

        f.write("O****(*****)\n")
        f.write("G0G90X0.0Y0.0\n")
        f.write("G0A-0.\n")
        f.write("G92\n")
        f.write("G40G50\n")
        f.write("M61\nM60\n")
        f.write("G0X-0.000\n")
        f.write("G0A0.\n")

        logger.debug(f"lncmi_cut: starting point theta={theta}, z={z}")
        # Generate toolpath points from helix geometry
        for i, (turn, pitch) in enumerate(
            zip(object.modelaxi.turns, object.modelaxi.pitch, strict=False)
        ):
            theta += turn * (2 * pi) * sign
            z -= turn * pitch
            logger.debug(
                f"lncmi_cut: i={i}, turn={turn}, pitch={pitch}, sign={sign}, theta={-sign * theta * angle_units}, z={z}, angle_units={angle_units}"
            )
            f.write(f"N{i+1}")
            if i == len(object.modelaxi.turns) - 1:
                f.write("G01")

            f.write("\t")
            f.write(f"X {-z * units:12.4f}\t")
            f.write(f"W {-sign * theta * angle_units:12.3f}\n")

        f.write("M50\nM29\nM30")
        f.write("%")


def salome_cut(object, filename: str, append: bool = False, z0: float = 0):
    """
    Generate helical cut file in SALOME format.

    Creates a cut file compatible with SALOME platform for 3D CAD modeling
    and geometry definition. The file contains tabulated (theta, z) coordinates
    defining the helical curve.

    Args:
        object: Helix or Bitter object containing the geometry definition.
                Must have attributes:
                - modelaxi: ModelAxi object with h (half-height), turns and pitch lists
                - odd: bool indicating helix handedness (affects sign)
        filename: Output filename for the cut file
        append: If True, append to existing file; if False, create new file
                (default: False)
        z0: Initial z-coordinate offset in millimeters (default: 0, unused in
            current implementation as starting point is modelaxi.h)

    Raises:
        FileExistsError: If file exists and append=False
        AttributeError: If object missing required attributes

    Example:
        >>> from python_magnetgeo import Helix, ModelAxi
        >>> modelaxi = ModelAxi("test", 50.0, [10.0, 15.0], [5.0, 5.0])
        >>> helix = Helix("H1", [10, 30], [0, 100], 2.5, True, False,
        ...               modelaxi, None, None)
        >>> salome_cut(helix, "helix_salome.dat")

    Output Format:
        Tab-delimited text file with columns:
        - Column 1: theta in radians
        - Column 2: Shape_id (always 0 in current implementation)
        - Column 3: z coordinate in millimeters

        Header line: #theta[rad]    Shape_id[]    tZ[mm]

    Notes:
        - Units: radians for angles, millimeters for distances
        - Starting point: z = modelaxi.h (half-height of the helix)
        - Sign convention: depends on helix handedness
          - If odd=True: sign = -1 (left-hand helix)
          - If odd=False: sign = +1 (right-hand helix)
        - Each row represents one point along the helical curve
        - Number of points = number of turn segments + 1 (initial point)

    Coordinate System:
        - theta: cumulative angular rotation from starting point
        - z: axial position, decreasing from modelaxi.h
        - For each segment: theta += turns * 2π * sign, z -= turns * pitch

    See Also:
        MagnetTools/MagnetField/Stack.cc write_salome_paramfile L1011
    """
    logger.info(f"salome_cut: filename={filename}")
    from math import pi

    sign = 1
    if object.odd:
        sign = -1

    z = object.modelaxi.h
    theta = 0
    shape_id = 0
    tab = "\t"

    # 'x' create file, 'a' append to file
    flag = "x"
    if append:
        flag = "a"
    logger.debug(f"salome_cut: open mode={flag}")
    with open(filename, flag) as f:
        # Write header
        f.write(f"#theta[rad]{tab}Shape_id[]{tab}tZ[mm]\n")

        # Write initial point
        f.write(f"{theta*(-sign):12.8f}{tab}{shape_id:8}{tab}{z:12.8f}\n")

        # Generate subsequent points from helix geometry
        for _, (turn, pitch) in enumerate(
            zip(object.modelaxi.turns, object.modelaxi.pitch, strict=False)
        ):
            theta += turn * (2 * pi) * sign
            z -= turn * pitch
            f.write(f"{theta*(-sign):12.8f}{tab}{shape_id:8}{tab}{z:12.8f}\n")


def catia_cut(object, filename: str, append: bool = False, z0: float = 0):
    """
    Generate helical cut file in CATIA-style tabular format.

    The output format mirrors HL-41/write_catia.cpp (write_catia_paramfile):
    a short commented header followed by a ``StartLoft/StartCurve`` block and
    one row per curve point with columns:
    ``R*theta[mm.rad]``, ``R[mm]``, ``Z[mm]``.

    Args:
        object: Helix or Bitter object containing the geometry definition.
                Must expose ``modelaxi.turns``, ``modelaxi.pitch`` and ``r``.
        filename: Base output filename.
        append: If True, append to output file; if False, create new file.
        z0: Reference axial origin in millimeters. If 0, uses the initial
            generated point (``modelaxi.h``).
    """
    logger.info(f"catia_cut: filename={filename}")

    sign = 1
    if not object.odd:
        sign = -1

    # C++ version receives R and Z0 from caller; here we derive sensible defaults.
    radius = (object.r[0] + object.r[1]) / 2.0
    z = object.modelaxi.h
    z_ref = z0 if z0 != 0 else z
    theta_deg = 0.0

    points = [(z, theta_deg)]
    for turn, pitch in zip(object.modelaxi.turns, object.modelaxi.pitch, strict=False):
        theta_deg += turn * 360.0 * sign
        z -= turn * pitch
        points.append((z, theta_deg))

    try:
        import importlib

        xlwt = importlib.import_module("xlwt")
    except ImportError as exc:
        raise RuntimeError(
            "catia_cut requires xlwt to write a real .xls file. "
            "Install it with: pip install 'python_magnetgeo[catia]'"
        ) from exc

    if append:
        raise RuntimeError("catia_cut append=True is not supported for .xls export")

    workbook = xlwt.Workbook()
    sheet = workbook.add_sheet("CATIA")

    row = 0
    sheet.write(row, 0, "# ---- Cut from here -----")
    row += 1
    sheet.write(row, 0, "# Fichier de decoupe Catia V5 R19")
    row += 1
    sheet.write(row, 0, f"# Fichier de decoupe Machine : {filename}")
    row += 1
    sheet.write(row, 0, f"# Decoupe helice {'gauche' if sign > 0 else 'droite'}")
    row += 2

    sheet.write(row, 0, "# Params")
    row += 1
    sheet.write(row, 0, f"# R = {radius} mm")
    row += 1
    sheet.write(row, 0, f"# Z0 = {z_ref} mm")
    row += 1
    sheet.write(row, 0, "#")
    row += 1
    sheet.write(row, 0, "# R*theta[mm.rad]")
    sheet.write(row, 1, "R[mm]")
    sheet.write(row, 2, "Z[mm]")
    row += 1
    sheet.write(row, 0, "# ---- To here -----")
    row += 1
    sheet.write(row, 0, "StartLoft")
    row += 1
    sheet.write(row, 0, "StartCurve")
    row += 1

    previous_theta = None
    for i, (z_point, theta_point_deg) in enumerate(points):
        if previous_theta is not None and abs(theta_point_deg) < abs(previous_theta):
            logger.warning(
                f"CATIA: Warning Point[{i}] dropped: {z_point},{theta_point_deg} "
                f"({points[i - 1][0]},{previous_theta})"
            )

        x_coord = theta_point_deg * radius * pi / 180.0 * (-sign)
        y_coord = radius
        z_coord = -(z_point - z_ref)
        sheet.write(row, 0, x_coord)
        sheet.write(row, 1, y_coord)
        sheet.write(row, 2, z_coord)
        row += 1
        previous_theta = theta_point_deg

    sheet.write(row, 0, "EndCurve")
    row += 1
    sheet.write(row, 0, "EndLoft")
    row += 1
    sheet.write(row, 0, "End")

    workbook.save(filename)


def create_cut(object, format: str, name: str, append: bool = False, z0: float = 0):
    """
    Create helical cut file in the specified format.

    Main interface function for generating cut files. Dispatches to the
    appropriate format-specific function (lncmi_cut or salome_cut) based
    on the format parameter.

    Args:
        object: Helix or Bitter object containing the geometry definition.
                Must have attributes:
                - modelaxi: ModelAxi object with geometry parameters
                - odd: bool indicating helix handedness
        format: Output format specification (case-insensitive):
                - "lncmi": LNCMI CAM format (G-code)
                - "salome": SALOME platform format (tabulated data)
        name: Base name for the output file (extension added automatically)
        append: If True, append to existing file; if False, create new file
                (default: False)
        z0: Initial z-coordinate offset in millimeters (default: 0)

    Returns:
        None: File is written to disk

    Raises:
        RuntimeError: If format is not supported
        FileExistsError: If file exists and append=False
        AttributeError: If object missing required attributes

    Example:
        >>> from python_magnetgeo import Helix, ModelAxi, Model3D, Shape
        >>> modelaxi = ModelAxi("axi", 50.0, [10.0, 15.0], [5.0, 5.0])
        >>> model3d = Model3D("3d", "SALOME", True, False)
        >>> shape = Shape("shape", "rect", [15.0], [90.0], [1], "ABOVE")
        >>> helix = Helix("H1", [10, 30], [0, 100], 2.5, True, False,
        ...               modelaxi, model3d, shape)
        >>>
        >>> # Create SALOME format cut file
        >>> create_cut(helix, "salome", "H1")
        >>> # Creates file: H1_cut_salome.dat
        >>>
        >>> # Create LNCMI format cut file
        >>> create_cut(helix, "lncmi", "H1")
        >>> # Creates file: H1_lncmi.iso

    Output Files:
        - LNCMI format: {name}_lncmi.iso
        - SALOME format: {name}_cut_salome.dat

    Notes:
        The format string is case-insensitive (e.g., "SALOME", "Salome",
        and "salome" are all valid).

    See Also:
        lncmi_cut: For LNCMI format details
        salome_cut: For SALOME format details
        catia_cut: For CATIA format details
    """

    dformat = {
        "lncmi": {"run": lncmi_cut, "extension": "_cut.iso"},
        "salome": {"run": salome_cut, "extension": "_cut_salome.dat"},
        "catia": {"run": catia_cut, "extension": "_cut_catia-V5R19.xls"},
    }

    try:
        format_cut = dformat[format.lower()]
    except KeyError as e:
        raise RuntimeError(
            f"create_cut: format={format} unsupported\nallowed formats are: {dformat.keys()}"
        ) from e

    # create file for shape: Shape_name.dat
    shape = getattr(object, "shape", None)
    if shape is not None:
        profile = getattr(shape, "profile", None)
        if profile is not None:
            profile.generate_dat_file(output_dir=".")

    write_cut = format_cut["run"]
    ext = format_cut["extension"]
    filename = f"{name}{ext}"
    write_cut(object, filename, append, z0)

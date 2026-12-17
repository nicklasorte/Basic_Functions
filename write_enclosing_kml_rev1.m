function write_enclosing_kml_rev1(enclosing_table, out_kml, options)
%WRITE_ENCLOSING_KML_REV1 Write the enclosing polyshapes to a KML file.
%
%   write_enclosing_kml_rev1(enclosing_table, out_kml) writes one polygon
%   placemark per row of enclosing_table (variables Name and Polyshape,
%   x = longitude, y = latitude in degrees, from enclosing_polyshape_rev1)
%   to out_kml. Each placemark is labeled with the row's Name.
%
%   Name-value options (defaults match the style of the source FSS KML:
%   red 3-pixel edges, white face at 50% opacity):
%     EdgeColor - polygon edge color (default "red")
%     LineWidth - edge width in pixels (default 3)
%     FaceColor - polygon face color (default "white")
%     FaceAlpha - face opacity, 0 to 1 (default 0.5)
%
%   Example:
%     enclosing_table = enclosing_polyshape_rev1(merged_table);
%     write_enclosing_kml_rev1(enclosing_table, "FSS_enclosing_10pt.kml")

arguments
    enclosing_table table
    out_kml (1,1) string {mustBeNonzeroLengthText}
    options.EdgeColor = "red"
    options.LineWidth (1,1) double {mustBePositive} = 3
    options.FaceColor = "white"
    options.FaceAlpha (1,1) double {mustBeInRange(options.FaceAlpha, 0, 1)} = 0.5
end

if ~all(ismember(["Name", "Polyshape"], enclosing_table.Properties.VariableNames))
    error("write_enclosing_kml_rev1:badTable", ...
        "enclosing_table must have variables Name and Polyshape (output of enclosing_polyshape_rev1).");
end

poly_name = string(enclosing_table.Name);
poly_in = enclosing_table.Polyshape;
num_poly = numel(poly_in);
if num_poly == 0
    error("write_enclosing_kml_rev1:emptyTable", "enclosing_table has no rows.");
end

% Convert each polyshape (x = lon, y = lat) to a geopolyshape for kmlwrite.
% boundary returns every ring; poly2cw puts outer rings clockwise in
% lon/lat, the order geopolyshape expects (same as kml_enclosing_points_rev8).
geo_shape = geopolyshape.empty(0, 1);
for k = 1:num_poly
    [ring_lon, ring_lat] = boundary(poly_in(k));
    if isempty(ring_lon)
        error("write_enclosing_kml_rev1:emptyPolygon", "%s (row %d) has no vertices.", poly_name(k), k);
    end
    [cw_lon, cw_lat] = poly2cw(ring_lon, ring_lat);
    geo_shape(k, 1) = geopolyshape(cw_lat, cw_lon);
end

kmlwrite(out_kml, table(geo_shape, VariableNames="Shape"), ...
    Name=cellstr(poly_name), ...
    EdgeColor=options.EdgeColor, LineWidth=options.LineWidth, ...
    FaceColor=options.FaceColor, FaceAlpha=options.FaceAlpha);
end
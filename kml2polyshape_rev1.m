function [poly_array, poly_names, poly_table] = kml2polyshape_rev1(kml_file, options)
%KML2POLYSHAPE_REV1 Read KML polygons into polyshape objects with their names.
%
%   [poly_array, poly_names, poly_table] = kml2polyshape_rev1(kml_file)
%   reads every polygon Placemark in kml_file and returns:
%     poly_array - N-by-1 polyshape array, x = longitude, y = latitude (deg)
%     poly_names - N-by-1 string array of Placemark <name> values
%     poly_table - table with variables Name (string) and Polyshape
%
%   Name-value options:
%     StripZeroWidth - true (default) removes zero-width characters
%                      (U+200B/C/D, U+FEFF) from names. KML exports often
%                      embed U+200B, so "AberdeenMD(SECAR)33" would not
%                      match a typed string without this.
%
%   Requires Mapping Toolbox (readgeotable, geotable2table).

arguments
    kml_file (1,1) string {mustBeFile}
    options.StripZeroWidth (1,1) logical = true
end

% Built-in KML reader; returns a geospatial table with geopolyshape Shapes.
geo_table = readgeotable(kml_file);

if ~all(geo_table.Shape.Geometry == "polygon")
    error("kml2polyshape_rev1:notPolygon", ...
        "KML file %s contains non-polygon geometry; only polygons are supported.", kml_file);
end

% Built-in conversion to vertex lists (NaN-separated when a polygon has holes or parts).
vertex_table = geotable2table(geo_table, ["Lat", "Lon"]);

num_poly = height(vertex_table);
poly_names = string(vertex_table.Name);
if options.StripZeroWidth
    % One pattern per character; a single char vector would match only the 4-char sequence.
    zero_width_chars = string(num2cell(char([8203, 8204, 8205, 65279])));
    poly_names = erase(poly_names, zero_width_chars);
end

% Custom loop: polyshape(cellX, cellY) merges all cells into ONE multi-region
% polyshape, so one polyshape per Placemark needs a per-row call.
poly_array = repmat(polyshape, num_poly, 1);
for k = 1:num_poly
    % KML rings repeat the first vertex at the end; polyshape handles the
    % closure, and KeepCollinearPoints preserves the KML vertices as written.
    poly_array(k) = polyshape(vertex_table.Lon{k}, vertex_table.Lat{k}, ...
        KeepCollinearPoints=true);
end

poly_table = table(poly_names, poly_array, VariableNames=["Name", "Polyshape"]);
end
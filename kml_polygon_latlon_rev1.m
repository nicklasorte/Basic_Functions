function lat_lon = kml_polygon_latlon_rev1(kml_file)
%KML_POLYGON_LATLON_REV1 Lat/lon vertices of the polygon(s) in a KML file.
%   lat_lon = KML_POLYGON_LATLON_REV1(kml_file) reads kml_file and returns
%   an N-by-2 array [lat lon] in degrees. Each ring is closed (the last
%   vertex repeats the first). When the file holds more than one polygon or
%   polygon part, NaN rows separate them.
%
%   Example:
%       lat_lon = kml_polygon_latlon_rev1("NTTR-CPA.kml");
%       geoplot(lat_lon(:,1), lat_lon(:,2))

arguments
    kml_file (1,1) string {mustBeFile}
end

kml_table = readgeotable(kml_file);
is_polygon = kml_table.Shape.Geometry == "polygon";
if ~any(is_polygon)
    error("kml_polygon_latlon_rev1:noPolygon", ...
        "No polygon found in '%s'.", kml_file);
end

% geotable2table returns each shape's vertices with NaN part separators.
vertex_table = geotable2table(kml_table(is_polygon, :), ["Lat", "Lon"]);
num_shapes = height(vertex_table);
lat_parts = cell(num_shapes, 1);
lon_parts = cell(num_shapes, 1);
for k = 1:num_shapes
    lat_parts{k} = [vertex_table.Lat{k}(:); NaN];
    lon_parts{k} = [vertex_table.Lon{k}(:); NaN];
end
lat_lon = [vertcat(lat_parts{:}), vertcat(lon_parts{:})];
lat_lon = lat_lon(1:end-1, :);   % drop the trailing NaN separator
end
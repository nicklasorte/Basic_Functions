function [pts_table, ring_lat, ring_lon] = kml_enclosing_points_rev2(kml_file, options)
%KML_ENCLOSING_POINTS_REV2 Generate N points around each KML polygon that enclose it.
%   pts_table = kml_enclosing_points_rev2(kml_file) reads every polygon in
%   kml_file and returns 10 points per polygon. Connected in order, the
%   points form a 10-sided polygon that fully contains the KML polygon.
%   Each side touches the polygon's convex hull, and the rotation of the
%   10-gon is chosen to minimize its area.
%
%   The function also saves two files next to kml_file (or where out_kml
%   and out_xlsx point):
%     <name>_enclosing_points.kml  - the points, named "<polygon> pt NN"
%     <name>_enclosing_points.xlsx - sheet "DMS": one row per polygon with
%         its name and Pt01_Lat, Pt01_Lon, ... in DDMMSSH / DDDMMSSH format
%         (for example 385412N, 0770600W), seconds rounded to the nearest
%         whole second; sheet "Decimal": one row per point in decimal degrees
%
%   [pts_table, ring_lat, ring_lon] = kml_enclosing_points_rev2(___) also
%   returns cell arrays of closed rings (first point repeated) for plotting.
%
%   Name-value options:
%     num_points - Points per polygon (default 10, minimum 3)
%     buffer_frac - Standoff added to every side, as a fraction of the
%                   polygon's largest dimension (default 0.02). A
%                   standoff above zero keeps all points distinct and
%                   strictly outside the polygon. With zero standoff,
%                   sides pass through polygon vertices and points can
%                   coincide.
%     buffer_m    - Extra standoff in meters, added to buffer_frac (default 0)
%     out_kml     - Output KML path (default <name>_enclosing_points.kml)
%     out_xlsx    - Output Excel path (default <name>_enclosing_points.xlsx)
%
%   Example:
%     pts = kml_enclosing_points_rev2("zones.kml", buffer_m=1000);
%     geoplot(pts.lat, pts.lon, "o")

arguments
    kml_file (1,1) string {mustBeFile}
    options.num_points (1,1) double {mustBeInteger, mustBeGreaterThanOrEqual(options.num_points, 3)} = 10
    options.buffer_frac (1,1) double {mustBeNonnegative} = 0.02   % default chosen for visible standoff, not from a standard
    options.buffer_m (1,1) double {mustBeNonnegative} = 0
    options.out_kml (1,1) string = ""
    options.out_xlsx (1,1) string = ""
end

[in_folder, in_name] = fileparts(kml_file);
if strlength(options.out_kml) == 0
    options.out_kml = fullfile(in_folder, in_name + "_enclosing_points.kml");
end
if strlength(options.out_xlsx) == 0
    options.out_xlsx = fullfile(in_folder, in_name + "_enclosing_points.xlsx");
end

geo_tbl = readgeotable(kml_file);
if ~isa(geo_tbl.Shape, "geopolyshape")
    error("kml_enclosing_points:noPolygons", ...
        "No polygons found in %s (Shape class is %s).", kml_file, class(geo_tbl.Shape));
end
coord_tbl = geotable2table(geo_tbl, ["lat", "lon"]);

num_poly = height(coord_tbl);
if ismember("Name", coord_tbl.Properties.VariableNames)
    poly_name = string(coord_tbl.Name);
else
    poly_name = "Polygon " + string((1:num_poly)');
end

num_pts = options.num_points;
wgs84 = wgs84Ellipsoid("m");
ring_lat = cell(num_poly, 1);
ring_lon = cell(num_poly, 1);
out_lat = NaN(num_pts, num_poly);
out_lon = NaN(num_pts, num_poly);

for k = 1:num_poly
    lat = coord_tbl.lat{k}(:);   % geotable2table returns row vectors
    lon = coord_tbl.lon{k}(:);
    keep = ~isnan(lat) & ~isnan(lon);   % drop ring separators; all rings get enclosed
    lat = lat(keep);
    lon = lon(keep);

    % Local east/north plane (meters) so the geometry is not distorted by lat/lon.
    lat0 = mean([min(lat) max(lat)]);
    lon0 = mean([min(lon) max(lon)]);
    [east, north] = geodetic2enu(lat, lon, 0, lat0, lon0, 0, wgs84);

    hull_idx = convhull(east, north);
    hull_xy = [east(hull_idx), north(hull_idx)];
    buffer_total_m = options.buffer_m + options.buffer_frac * max(pdist(hull_xy));

    % Choose the rotation that minimizes area. A coarse grid first, then
    % fminbnd, because area vs. rotation can have several local minima.
    sector = 2*pi/num_pts;
    area_fcn = @(phi) polyarea_of(enclosing_ngon(hull_xy, phi, num_pts, buffer_total_m));
    phi_grid = linspace(0, sector, 73);
    phi_grid(end) = [];
    grid_area = arrayfun(area_fcn, phi_grid);
    [~, best] = min(grid_area);
    step = phi_grid(2) - phi_grid(1);
    phi_best = fminbnd(area_fcn, phi_grid(best) - step, phi_grid(best) + step);

    ngon_xy = enclosing_ngon(hull_xy, phi_best, num_pts, buffer_total_m);

    % Fail loudly if any input vertex falls outside the result.
    [in_ngon, on_ngon] = inpolygon(east, north, ngon_xy(:,1), ngon_xy(:,2));
    if ~all(in_ngon | on_ngon)
        error("kml_enclosing_points:notEnclosed", ...
            "Enclosing points for %s do not contain all vertices.", poly_name(k));
    end

    [p_lat, p_lon] = enu2geodetic(ngon_xy(:,1), ngon_xy(:,2), 0, lat0, lon0, 0, wgs84);
    out_lat(:, k) = p_lat;
    out_lon(:, k) = p_lon;
    ring_lat{k} = [p_lat; p_lat(1)];
    ring_lon{k} = [p_lon; p_lon(1)];
end

polygon_index = repelem((1:num_poly)', num_pts, 1);   % explicit 1: repelem of a scalar returns a row
point_index = repmat((1:num_pts)', num_poly, 1);
polygon_name = repelem(poly_name, num_pts, 1);
pts_table = table(polygon_index, polygon_name, point_index, out_lat(:), out_lon(:), ...
    VariableNames=["polygon_index", "polygon_name", "point_index", "lat", "lon"]);

% KML of the points
point_names = pts_table.polygon_name + " pt " + compose("%02d", pts_table.point_index);
kmlwritepoint(options.out_kml, pts_table.lat, pts_table.lon, Name=point_names);

% Excel, sheet "DMS": one row per polygon, lat/lon columns alternating per point
lat_dms = reshape(deg_to_dms_text(out_lat(:), "lat"), num_pts, num_poly)';
lon_dms = reshape(deg_to_dms_text(out_lon(:), "lon"), num_pts, num_poly)';
dms_cells = strings(num_poly, 2*num_pts);
dms_cells(:, 1:2:end) = lat_dms;
dms_cells(:, 2:2:end) = lon_dms;
pt_label = compose("Pt%02d", (1:num_pts)');
dms_names = reshape([pt_label + "_Lat", pt_label + "_Lon"]', 1, []);
dms_tbl = [table(poly_name, VariableNames="Polygon_Name"), ...
    array2table(dms_cells, VariableNames=dms_names)];
writetable(dms_tbl, options.out_xlsx, Sheet="DMS", WriteMode="replacefile");

% Sheet "Decimal": full-precision decimal degrees, one row per point
writetable(pts_table, options.out_xlsx, Sheet="Decimal");
end

function txt = deg_to_dms_text(deg, axis_type)
% Custom: degrees2dms returns fractional seconds and does not round, so
% rounding its seconds can give 60 with no carry into minutes. Rounding the
% total arc-seconds first carries correctly.
total_sec = round(abs(deg) * 3600);
d = floor(total_sec / 3600);
m = floor(mod(total_sec, 3600) / 60);
s = mod(total_sec, 60);
if axis_type == "lat"
    hemi = repmat("N", size(deg));
    hemi(deg < 0) = "S";
    txt = compose("%02d%02d%02d", d, m, s) + hemi;
else
    hemi = repmat("E", size(deg));
    hemi(deg < 0) = "W";
    txt = compose("%03d%02d%02d", d, m, s) + hemi;
end
end

function ngon_xy = enclosing_ngon(hull_xy, phi, num_pts, buffer_m)
% Custom: no built-in returns a fixed-vertex-count enclosing polygon.
% polybuffer and convhull keep the hull's vertex count, and reducepoly
% simplifies inward, so it can cut off parts of the polygon.
% Each side is a tangent line at angle theta to the hull grown by buffer_m
% (support function h(theta) + buffer_m), and adjacent tangent lines
% intersect at the output vertices.
theta = phi + (0:num_pts-1)' * 2*pi/num_pts;
normal = [cos(theta), sin(theta)];
support = max(hull_xy * normal', [], 1)' + buffer_m;
ngon_xy = zeros(num_pts, 2);
for i = 1:num_pts
    j = mod(i, num_pts) + 1;
    ngon_xy(i, :) = ([normal(i,:); normal(j,:)] \ [support(i); support(j)])';
end
end

function a = polyarea_of(xy)
a = polyarea(xy(:,1), xy(:,2));
end
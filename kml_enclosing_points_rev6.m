function [pts_table, ring_lat, ring_lon] = kml_enclosing_points_rev6(kml_file, options)
%KML_ENCLOSING_POINTS_REV6 Generate N points around each KML polygon that enclose it.
%   pts_table = kml_enclosing_points_rev6(kml_file) reads every polygon in
%   kml_file and returns 10 points per polygon. Connected in order, the
%   points form a 10-sided polygon that fully contains the KML polygon.
%   Each side touches the polygon's convex hull, and the rotation of the
%   10-gon is chosen to minimize its area.
%
%   The function also saves two files next to kml_file (or where out_kml
%   and out_xlsx point):
%     <name>_enclosing_points.kml  - the points, named "<polygon> pt NN"
%     <name>_enclosing_points.xlsx - sheet "CPA": the AMBIT 3.45 GHz CPA/PUA
%         table layout (NTIA letter to FCC, Feb. 19, 2021, enclosure):
%         Location name | CPA Latitude | CPA Longitude |
%         CPA Radius (km) | PUA Latitude | PUA Longitude | PUA Radius (km).
%         Each polygon's points are stacked down the latitude and longitude
%         columns; the name and N/A cells appear on its first row only.
%         Location name is the placemark name from the KML.
%         Coordinates are DMS text such as 37° 28’ 34”, seconds rounded to
%         the nearest whole second. The AMBIT table has no hemisphere
%         letter; see the hemisphere option for zones outside N/W.
%         Sheet "Decimal": one row per point in decimal degrees.
%
%   [pts_table, ring_lat, ring_lon] = kml_enclosing_points_rev6(___) also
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
%     hemisphere  - "auto" (default): no hemisphere letters when every point
%                   is N/W, as in the AMBIT table; otherwise letters on every
%                   coordinate (37° 28’ 34” N, 144° 47’ 12” E) and a warning
%                   that names the zones outside N/W.
%                   "none": never add letters; error if any point is not N/W.
%                   "letters": always add letters.
%
%   Example:
%     pts = kml_enclosing_points_rev6("zones.kml", buffer_m=1000);
%     geoplot(pts.lat, pts.lon, "o")

arguments
    kml_file (1,1) string {mustBeFile}
    options.num_points (1,1) double {mustBeInteger, mustBeGreaterThanOrEqual(options.num_points, 3)} = 10
    options.buffer_frac (1,1) double {mustBeNonnegative} = 0.02   % default chosen for visible standoff, not from a standard
    options.buffer_m (1,1) double {mustBeNonnegative} = 0
    options.out_kml (1,1) string = ""
    options.out_xlsx (1,1) string = ""
    options.hemisphere (1,1) string {mustBeMember(options.hemisphere, ["auto", "none", "letters"])} = "auto"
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
    if isempty(lat)
        error("kml_enclosing_points:emptyPolygon", "%s (row %d) has no coordinates.", poly_name(k), k);
    end
    if any(abs(lat) >= 90)
        error("kml_enclosing_points:globalPolygon", ...
            "%s reaches a pole, so its ring order is reversed and it covers the rest of the globe. Reverse its vertex order.", poly_name(k));
    end
    if max(lon) - min(lon) > 180
        error("kml_enclosing_points:antimeridian", ...
            "%s (row %d) spans more than 180 degrees of longitude, likely crossing the 180th meridian. Split it or shift its longitudes.", poly_name(k), k);
    end

    % Local east/north plane (meters) so the geometry is not distorted by lat/lon.
    lat0 = mean([min(lat) max(lat)]);
    lon0 = mean([min(lon) max(lon)]);
    [east, north] = geodetic2enu(lat, lon, 0, lat0, lon0, 0, wgs84);

    % A placemark can collapse to a point or a line (fewer than 3 unique
    % vertices, or all vertices collinear). convhull fails on
    % those, but the enclosing polygon only needs the support function, so
    % the unique points stand in for the hull.
    xy_unique = unique([east, north], "rows");
    has_area = size(xy_unique, 1) >= 3 && rank(xy_unique - mean(xy_unique, 1)) == 2;
    if has_area
        hull_xy = xy_unique(convhull(xy_unique), :);
    else
        hull_xy = xy_unique;
        warning("kml_enclosing_points:degenerate", ...
            "%s (row %d) has %d unique vertices and no area; enclosing it as a point or line.", ...
            poly_name(k), k, size(xy_unique, 1));
    end

    if size(hull_xy, 1) > 1
        max_width_m = max(pdist(hull_xy));
    else
        max_width_m = 0;
    end
    buffer_total_m = options.buffer_m + options.buffer_frac * max_width_m;
    if buffer_total_m <= 0
        error("kml_enclosing_points:zeroBuffer", ...
            "%s (row %d) is a single point, so buffer_frac gives no gap. Set buffer_m > 0.", poly_name(k), k);
    end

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

% Excel, sheet "CPA": AMBIT CPA/PUA table layout, points stacked per polygon
outside_nw = any(out_lat < 0, 1) | any(out_lon > 0, 1);   % per polygon
switch options.hemisphere
    case "letters"
        use_letters = true;
    case "none"
        if any(outside_nw)
            error("kml_enclosing_points:hemisphere", ...
                "Zones outside N latitude / W longitude need hemisphere letters: %s. Use hemisphere=""auto"" or ""letters"".", ...
                strjoin(poly_name(outside_nw), ", "));
        end
        use_letters = false;
    otherwise   % "auto"
        use_letters = any(outside_nw);
        if use_letters
            warning("kml_enclosing_points:hemisphereLetters", ...
                "Zones outside N latitude / W longitude, so hemisphere letters were added to every coordinate: %s", ...
                strjoin(poly_name(outside_nw), ", "));
        end
end
first_row = point_index == 1;
blank = strings(height(pts_table), 1);
na_first = blank;
na_first(first_row) = "N/A";
name_col = blank;
name_col(first_row) = poly_name;
cpa_tbl = table(name_col, deg_to_dms_text(pts_table.lat, "lat", use_letters), ...
    deg_to_dms_text(pts_table.lon, "lon", use_letters), na_first, na_first, na_first, na_first, ...
    VariableNames=["Location name", "CPA Latitude", "CPA Longitude", ...
    "CPA Radius (km)", "PUA Latitude", "PUA Longitude", "PUA Radius (km)"]);
writetable(cpa_tbl, options.out_xlsx, Sheet="CPA", WriteMode="replacefile");

% Sheet "Decimal": full-precision decimal degrees, one row per point
writetable(pts_table, options.out_xlsx, Sheet="Decimal");
end

function txt = deg_to_dms_text(deg, axis_type, use_letters)
% Custom: degrees2dms returns fractional seconds and does not round, so
% rounding its seconds can give 60 with no carry into minutes. Rounding the
% total arc-seconds first carries correctly. Format matches the AMBIT
% table: 37° 28’ 34” (curly quotes, no hemisphere letter).
total_sec = round(abs(deg) * 3600);
d = floor(total_sec / 3600);
m = floor(mod(total_sec, 3600) / 60);
s = mod(total_sec, 60);
deg_sym = char(176);   % °  (char codes keep the .m file ASCII-safe for any encoding)
min_sym = char(8217);  % ’
sec_sym = char(8221);  % ”
txt = compose("%d" + deg_sym + " %02d" + min_sym + " %02d" + sec_sym, d, m, s);
if use_letters
    if axis_type == "lat"
        hemi = repmat(" N", size(deg));
        hemi(deg < 0) = " S";
    else
        hemi = repmat(" W", size(deg));
        hemi(deg > 0) = " E";
    end
    txt = txt + hemi;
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
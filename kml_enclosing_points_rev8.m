function [pts_table, ring_lat, ring_lon] = kml_enclosing_points_rev8(kml_file, options)
%KML_ENCLOSING_POINTS_REV8 Generate N points around each KML polygon that enclose it.
%   pts_table = kml_enclosing_points_rev8(kml_file) reads every polygon in
%   kml_file and returns 10 points per polygon. Connected in order, the
%   points form a 10-sided polygon that fully contains the KML polygon.
%   By default the 10-gon may be concave so it follows the polygon's shape:
%   the polygon is grown by the buffer, then simplified to 10 vertices with
%   steps that only ever add area, choosing the smallest addition each time.
%   With shape="convex", each side touches the polygon's convex hull and the
%   rotation of the 10-gon is chosen to minimize its area.
%
%   The function also saves two files next to kml_file (or where out_kml
%   and out_xlsx point):
%     <name>_enclosing_points.kml  - one enclosing polygon per KML
%         placemark, with the placemark's name
%     <name>_enclosing_points.xlsx - sheet "DMS": Name | Latitude | Longitude,
%         modeled on the AMBIT 3.45 GHz CPA table (NTIA letter to FCC,
%         Feb. 19, 2021, enclosure). Each polygon's points are stacked down
%         the latitude and longitude columns; the name appears on its first
%         row only. Name is the placemark name from the KML.
%         Coordinates are DMS text such as 37° 28’ 34”, seconds rounded to
%         the nearest whole second. The AMBIT table has no hemisphere
%         letter; see the hemisphere option for zones outside N/W.
%         Sheet "Decimal": one row per point in decimal degrees.
%
%   [pts_table, ring_lat, ring_lon] = kml_enclosing_points_rev8(___) also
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
%     shape       - "concave" (default) or "convex". Point and line
%                   placemarks, and placemarks whose buffered outline is
%                   more than one piece, use the convex fit (with a warning).
%     hemisphere  - "auto" (default): no hemisphere letters when every point
%                   is N/W, as in the AMBIT table; otherwise letters on every
%                   coordinate (37° 28’ 34” N, 144° 47’ 12” E) and a warning
%                   that names the zones outside N/W.
%                   "none": never add letters; error if any point is not N/W.
%                   "letters": always add letters.
%
%   Example:
%     pts = kml_enclosing_points_rev8("zones.kml", buffer_m=1000);
%     geoplot(pts.lat, pts.lon, "o")

arguments
    kml_file (1,1) string {mustBeFile}
    options.num_points (1,1) double {mustBeInteger, mustBeGreaterThanOrEqual(options.num_points, 3)} = 10
    options.buffer_frac (1,1) double {mustBeNonnegative} = 0.02   % default chosen for visible standoff, not from a standard
    options.buffer_m (1,1) double {mustBeNonnegative} = 0
    options.out_kml (1,1) string = ""
    options.out_xlsx (1,1) string = ""
    options.hemisphere (1,1) string {mustBeMember(options.hemisphere, ["auto", "none", "letters"])} = "auto"
    options.shape (1,1) string {mustBeMember(options.shape, ["concave", "convex"])} = "concave"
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
    lat_rings = coord_tbl.lat{k}(:);   % geotable2table returns row vectors; NaN separates rings
    lon_rings = coord_tbl.lon{k}(:);
    lat = lat_rings;
    lon = lon_rings;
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
    [east_rings, north_rings] = geodetic2enu(lat_rings, lon_rings, 0, lat0, lon0, 0, wgs84);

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

    ngon_xy = [];
    if options.shape == "concave" && has_area
        ngon_xy = enclosing_concave(east_rings, north_rings, num_pts, buffer_total_m);
        if isempty(ngon_xy)
            warning("kml_enclosing_points:convexFallback", ...
                "%s (row %d): buffered outline is not a single ring; using the convex fit.", poly_name(k), k);
        end
    end
    if isempty(ngon_xy)
        % Convex fit. Choose the rotation that minimizes area: a coarse grid
        % first, then fminbnd, because area vs. rotation has local minima.
        sector = 2*pi/num_pts;
        area_fcn = @(phi) polyarea_of(enclosing_ngon(hull_xy, phi, num_pts, buffer_total_m));
        phi_grid = linspace(0, sector, 73);
        phi_grid(end) = [];
        grid_area = arrayfun(area_fcn, phi_grid);
        [~, best] = min(grid_area);
        step = phi_grid(2) - phi_grid(1);
        phi_best = fminbnd(area_fcn, phi_grid(best) - step, phi_grid(best) + step);
        ngon_xy = enclosing_ngon(hull_xy, phi_best, num_pts, buffer_total_m);
    end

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

% KML of the enclosing polygons, one placemark per input polygon
ngon_shape = geopolyshape.empty(0, 1);
for k = 1:num_poly
    [cw_lon, cw_lat] = poly2cw(out_lon(:, k), out_lat(:, k));   % geopolyshape outer rings are clockwise in lon/lat
    ngon_shape(k, 1) = geopolyshape(cw_lat, cw_lon);
end
kmlwrite(options.out_kml, table(ngon_shape, VariableNames="Shape"), Name=cellstr(poly_name));

% Excel, sheet "DMS": name, latitude, longitude, points stacked per polygon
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
name_col = strings(height(pts_table), 1);
name_col(point_index == 1) = poly_name;
dms_tbl = table(name_col, deg_to_dms_text(pts_table.lat, "lat", use_letters), ...
    deg_to_dms_text(pts_table.lon, "lon", use_letters), ...
    VariableNames=["Name", "Latitude", "Longitude"]);
writetable(dms_tbl, options.out_xlsx, Sheet="DMS", WriteMode="replacefile");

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

function ring_xy = enclosing_concave(east, north, num_pts, buffer_m)
% Concave enclosing polygon with exactly num_pts vertices, or [] when the
% buffered outline is not one ring. Built-ins do the geometry (polyshape,
% rmholes, polybuffer, poly2ccw, subtract). The vertex reduction is custom:
% reducepoly (Image Processing, not installed) and reducem simplify by
% distance and can cut inward through the polygon. Here every step adds
% area, so the result still contains the buffered polygon:
%   - remove a reflex vertex (the chord lies outside), or
%   - collapse an edge b-c by extending its neighbor edges a-b and d-c to
%     their intersection p (adds triangle b-p-c outside the edge).
% Each step takes the smallest added area that keeps the ring simple.
warn_state = warning("off", "MATLAB:polyshape:repairedBySimplify");
restore_warn = onCleanup(@() warning(warn_state));
ring_xy = [];
orig = rmholes(polyshape(east, north));
grown = rmholes(polybuffer(orig, buffer_m, JointType="miter"));
if grown.NumRegions ~= 1
    return
end
[bx, by] = boundary(grown);
keep = ~isnan(bx);
v = [bx(keep), by(keep)];
if isequal(v(1, :), v(end, :))
    v(end, :) = [];
end
[vx, vy] = poly2ccw(v(:, 1), v(:, 2));
v = [vx, vy];
cross2 = @(p, q) p(:, 1).*q(:, 2) - p(:, 2).*q(:, 1);

while size(v, 1) > num_pts
    n = size(v, 1);
    a = circshift(v, 1);    % previous vertex
    c = circshift(v, -1);   % next vertex
    d = circshift(v, -2);   % vertex after next
    % Remove vertex i: area change = -signed area of triangle (a, v, c).
    add_remove = -0.5 * cross2(v - a, c - a);
    add_remove(add_remove < 0) = inf;            % convex vertex: would cut inward
    % Collapse edge i (v_i -> v_i+1): p = v_i + t*(v_i - a) = c + s*(c - d).
    u = v - a;
    e = c - d;
    den = cross2(u, e);
    t_par = cross2(c - v, e) ./ den;
    s_par = cross2(c - v, u) ./ den;
    p = v + t_par .* u;
    add_collapse = 0.5 * cross2(p - v, c - v);
    bad = ~(t_par > 0 & s_par > 0 & add_collapse >= 0) | abs(den) < eps(max(abs(v(:))))^0.5;
    add_collapse(bad) = inf;
    [cost, order] = sort([add_remove; add_collapse]);
    accepted = false;
    for j = find(isfinite(cost))'
        idx = order(j);
        if idx <= n
            trial = v([1:idx-1, idx+1:n], :);
        else
            i = idx - n;
            nxt = mod(i, n) + 1;
            trial = v;
            trial(i, :) = p(i, :);
            trial(nxt, :) = [];
        end
        if is_simple_ring(trial)
            v = trial;
            accepted = true;
            break
        end
    end
    if ~accepted
        return
    end
end

% Fewer vertices than requested (a simple shape): split the longest edges.
while size(v, 1) < num_pts
    edge_len = vecnorm(circshift(v, -1) - v, 2, 2);
    [~, i] = max(edge_len);
    mid = (v(i, :) + v(mod(i, size(v, 1)) + 1, :)) / 2;
    v = [v(1:i, :); mid; v(i+1:end, :)];
end

% Fail-safe: the ring must contain the original polygon.
ring_ps = polyshape(v);
missing = area(subtract(orig, ring_ps));
if ~is_simple_ring(v) || missing > 1e-9 * area(orig)
    return
end
ring_xy = v;
end

function ok = is_simple_ring(xy)
% True when xy is one ring that does not cross itself. issimplified is not
% used because it also rejects collinear vertices, which are harmless here.
% A crossing ring splits into several regions, or its simplified area
% differs from its signed shoelace area.
ps = polyshape(xy);
ring_area = abs(polyarea(xy(:, 1), xy(:, 2)));
ok = ps.NumRegions == 1 && ps.NumHoles == 0 && abs(area(ps) - ring_area) <= 1e-9 * max(area(ps), eps);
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
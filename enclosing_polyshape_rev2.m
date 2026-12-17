function enclosing_table = enclosing_polyshape_rev2(merged_table, options)
%ENCLOSING_POLYSHAPE_REV2 Fit an N-point enclosing polyshape around each zone.
%
%   enclosing_table = enclosing_polyshape_rev2(merged_table) takes the table
%   from merge_overlap_polyshape_rev2 (variables Name and Polyshape, with
%   x = longitude and y = latitude in degrees) and returns one 10-vertex
%   polyshape per row that fully contains that row's polygon. Uses the
%   geometry from kml_enclosing_points_rev8; no files are written.
%
%   rev2: no buffer by default. The 10-gon hugs the zone: edges and
%   vertices may lie on the zone's boundary. Set BufferFrac or BufferM to
%   add a standoff as in rev1.
%
%   By default the 10-gon may be concave so it follows the zone's shape:
%   the zone (grown by the buffer, if any) is simplified to 10 vertices
%   with steps that only ever add area. With Shape="convex", each side
%   touches the zone's convex hull and the rotation is chosen to minimize
%   area.
%   A zone whose buffered outline is more than one piece (for example a
%   merged site whose zones do not overlap) uses the convex fit, with a
%   warning, so one 10-gon encloses all pieces.
%
%   enclosing_table variables:
%     Name      - zone name from merged_table
%     Polyshape - N-vertex enclosing polyshape (x = lon, y = lat, degrees)
%
%   Name-value options:
%     NumPoints  - vertices per polygon (default 10, minimum 3)
%     BufferFrac - standoff on every side as a fraction of the zone's
%                  largest dimension (default 0; rev1 used 0.02)
%     BufferM    - extra standoff in meters, added to BufferFrac (default 0)
%
%   With zero buffer, a convex fit whose consecutive sides pass through the
%   same hull vertex would repeat that vertex; the function then errors
%   (vertexCount) rather than return fewer than NumPoints vertices. Add a
%   small BufferM in that case.
%     Shape      - "concave" (default) or "convex"

arguments
    merged_table table
    options.NumPoints (1,1) double {mustBeInteger, mustBeGreaterThanOrEqual(options.NumPoints, 3)} = 10
    options.BufferFrac (1,1) double {mustBeNonnegative} = 0
    options.BufferM (1,1) double {mustBeNonnegative} = 0
    options.Shape (1,1) string {mustBeMember(options.Shape, ["concave", "convex"])} = "concave"
end

if ~all(ismember(["Name", "Polyshape"], merged_table.Properties.VariableNames))
    error("enclosing_polyshape_rev2:badTable", ...
        "merged_table must have variables Name and Polyshape (output of merge_overlap_polyshape_rev2).");
end

poly_name = string(merged_table.Name);
poly_in = merged_table.Polyshape;
num_poly = numel(poly_in);
num_pts = options.NumPoints;
m_per_deg = deg2km(1) * 1000;   % meters per degree of latitude, spherical Earth (Mapping Toolbox default radius)
poly_out = repmat(polyshape, num_poly, 1);

for k = 1:num_poly
    % boundary returns every ring (all regions and holes), NaN-separated.
    [lon_rings, lat_rings] = boundary(poly_in(k));
    keep = ~isnan(lat_rings) & ~isnan(lon_rings);   % all rings get enclosed
    lat = lat_rings(keep);
    lon = lon_rings(keep);
    if isempty(lat)
        error("enclosing_polyshape_rev2:emptyPolygon", "%s (row %d) has no vertices.", poly_name(k), k);
    end
    if max(lon) - min(lon) > 180
        error("enclosing_polyshape_rev2:antimeridian", ...
            "%s (row %d) spans more than 180 degrees of longitude, likely crossing the 180th meridian.", poly_name(k), k);
    end

    % Local plane in meters, scaled linearly from lon/lat (equirectangular at
    % the zone center). rev1 used geodetic2enu, but ENU is not linear in
    % lon/lat: a straight ENU edge that touches the zone bows into it once
    % converted back, which a buffer hid. A linear map keeps straight edges
    % straight in the output polyshape, so zero-buffer containment holds in
    % lon/lat. Over a zone a few tens of km wide, the east-west scale error
    % from using cos(lat0) is well under 1%.
    lat0 = mean([min(lat) max(lat)]);
    lon0 = mean([min(lon) max(lon)]);
    m_per_deg_lon = m_per_deg * cosd(lat0);
    east = (lon - lon0) * m_per_deg_lon;
    north = (lat - lat0) * m_per_deg;
    east_rings = (lon_rings - lon0) * m_per_deg_lon;
    north_rings = (lat_rings - lat0) * m_per_deg;

    xy_unique = unique([east, north], "rows");
    has_area = size(xy_unique, 1) >= 3 && rank(xy_unique - mean(xy_unique, 1)) == 2;
    if has_area
        hull_xy = xy_unique(convhull(xy_unique), :);
    else
        hull_xy = xy_unique;
        warning("enclosing_polyshape_rev2:degenerate", ...
            "%s (row %d) has %d unique vertices and no area; enclosing it as a point or line.", ...
            poly_name(k), k, size(xy_unique, 1));
    end

    if size(hull_xy, 1) > 1
        max_width_m = max(pdist(hull_xy));
    else
        max_width_m = 0;
    end
    buffer_total_m = options.BufferM + options.BufferFrac * max_width_m;
    if buffer_total_m <= 0 && max_width_m == 0
        error("enclosing_polyshape_rev2:zeroBuffer", ...
            "%s (row %d) is a single point; an enclosing polygon needs BufferM > 0.", poly_name(k), k);
    end

    ngon_xy = [];
    if options.Shape == "concave" && has_area
        ngon_xy = enclosing_concave(east_rings, north_rings, num_pts, buffer_total_m);
        if isempty(ngon_xy)
            warning("enclosing_polyshape_rev2:convexFallback", ...
                "%s (row %d): buffered outline is not a single ring; using the convex fit.", poly_name(k), k);
        end
    end
    if isempty(ngon_xy)
        % Convex fit: coarse rotation grid, then fminbnd (area vs. rotation has local minima).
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

    % Fail loudly if the result does not contain the zone. With zero buffer,
    % zone vertices lie on the 10-gon's edges, where inpolygon's exact
    % on-edge test fails by round-off, so zones with area use a relative
    % area tolerance instead (same test as enclosing_concave's fail-safe).
    if has_area
        warn_state = warning("off", "MATLAB:polyshape:repairedBySimplify");
        zone_ps = polyshape(east_rings, north_rings);
        warning(warn_state);
        missing_area = area(subtract(zone_ps, polyshape(ngon_xy, KeepCollinearPoints=true)));
        is_enclosed = missing_area <= 1e-9 * area(zone_ps);
    else
        [in_ngon, on_ngon] = inpolygon(east, north, ngon_xy(:,1), ngon_xy(:,2));
        is_enclosed = all(in_ngon | on_ngon);
    end
    if ~is_enclosed
        error("enclosing_polyshape_rev2:notEnclosed", ...
            "Enclosing polygon for %s does not contain all vertices.", poly_name(k));
    end

    p_lon = lon0 + ngon_xy(:,1) / m_per_deg_lon;
    p_lat = lat0 + ngon_xy(:,2) / m_per_deg;
    poly_out(k) = polyshape(p_lon, p_lat, KeepCollinearPoints=true);
    if poly_out(k).NumRegions ~= 1 || size(poly_out(k).Vertices, 1) ~= num_pts
        error("enclosing_polyshape_rev2:vertexCount", ...
            "%s (row %d): enclosing polyshape has %d vertices and %d regions; expected %d and 1.", ...
            poly_name(k), k, size(poly_out(k).Vertices, 1), poly_out(k).NumRegions, num_pts);
    end
end

enclosing_table = table(poly_name, poly_out, VariableNames=["Name", "Polyshape"]);
end

function ring_xy = enclosing_concave(east, north, num_pts, buffer_m)
% From kml_enclosing_points_rev8. Concave enclosing polygon with exactly
% num_pts vertices, or [] when the buffered outline is not one ring.
% Built-ins do the geometry (polyshape, rmholes, polybuffer, poly2ccw,
% subtract). The vertex reduction is custom: reducepoly (Image Processing,
% not installed) and reducem simplify by distance and can cut inward.
% Every step adds area, so the result still contains the buffered polygon:
%   - remove a reflex vertex (the chord lies outside), or
%   - collapse an edge b-c by extending its neighbor edges a-b and d-c to
%     their intersection p (adds triangle b-p-c outside the edge).
% Each step takes the smallest added area that keeps the ring simple.
warn_state = warning("off", "MATLAB:polyshape:repairedBySimplify");
restore_warn = onCleanup(@() warning(warn_state));
ring_xy = [];
orig = rmholes(polyshape(east, north));
if buffer_m > 0
    grown = rmholes(polybuffer(orig, buffer_m, JointType="miter"));
else
    grown = orig;   % rev2: no buffer, simplify the zone outline itself
end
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
% From kml_enclosing_points_rev8. True when xy is one ring that does not
% cross itself. issimplified is not used because it also rejects collinear
% vertices, which are harmless here.
ps = polyshape(xy);
ring_area = abs(polyarea(xy(:, 1), xy(:, 2)));
ok = ps.NumRegions == 1 && ps.NumHoles == 0 && abs(area(ps) - ring_area) <= 1e-9 * max(area(ps), eps);
end

function ngon_xy = enclosing_ngon(hull_xy, phi, num_pts, buffer_m)
% From kml_enclosing_points_rev8. No built-in returns a fixed-vertex-count
% enclosing polygon. Each side is a tangent line at angle theta to the hull
% grown by buffer_m; adjacent tangent lines intersect at the vertices.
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
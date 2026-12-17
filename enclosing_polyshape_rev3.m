function enclosing_table = enclosing_polyshape_rev3(merged_table, options)
%ENCLOSING_POLYSHAPE_REV3 Fit an N-point enclosing polyshape around each zone.
%
%   enclosing_table = enclosing_polyshape_rev3(merged_table) takes the table
%   from merge_overlap_polyshape_rev2 (variables Name and Polyshape, with
%   x = longitude and y = latitude in degrees) and returns one 10-vertex
%   polyshape per row that fully contains that row's polygon. Uses the
%   geometry from kml_enclosing_points_rev8; no files are written.
%
%   rev3: area minimization. The concave fit now reduces the outline in
%   stages and, after each stage, shrinks the ring by moving one vertex at
%   a time (each move keeps the zone inside). The convex fit is refined the
%   same way, and the smaller of the two is returned. On a spiky test zone
%   this cut the area by 19% at 10 points and 23% at 16 points versus
%   rev2. Refine=false skips the vertex moves but still returns the smaller
%   of the concave and convex fits.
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
%     Shape      - "concave" (default): best of the refined concave and
%                  refined convex fits. "convex": convex fit only, not
%                  refined, so the result stays convex.
%     Refine     - true (default) runs the area-reducing vertex moves
%
%   With zero buffer, a convex fit can repeat a vertex where several sides
%   pass through the same sharp corner; rev3 splits the longest edges to
%   restore NumPoints vertices (the shape is unchanged).
%
%   A nonzero buffer now grows the zone with round joints (rev2: miter),
%   which is the true standoff distance.
%
%   Run time: about 1-3 s per zone for a few hundred vertices, more for
%   detailed outlines or NumPoints above 10.

arguments
    merged_table table
    options.NumPoints (1,1) double {mustBeInteger, mustBeGreaterThanOrEqual(options.NumPoints, 3)} = 10
    options.BufferFrac (1,1) double {mustBeNonnegative} = 0
    options.BufferM (1,1) double {mustBeNonnegative} = 0
    options.Shape (1,1) string {mustBeMember(options.Shape, ["concave", "convex"])} = "concave"
    options.Refine (1,1) logical = true
end

if ~all(ismember(["Name", "Polyshape"], merged_table.Properties.VariableNames))
    error("enclosing_polyshape_rev3:badTable", ...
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
        error("enclosing_polyshape_rev3:emptyPolygon", "%s (row %d) has no vertices.", poly_name(k), k);
    end
    if max(lon) - min(lon) > 180
        error("enclosing_polyshape_rev3:antimeridian", ...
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
        warning("enclosing_polyshape_rev3:degenerate", ...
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
        error("enclosing_polyshape_rev3:zeroBuffer", ...
            "%s (row %d) is a single point; an enclosing polygon needs BufferM > 0.", poly_name(k), k);
    end

    % Zone outline to enclose (grown by the buffer, if any), holes removed.
    if has_area
        warn_state = warning("off", "MATLAB:polyshape:repairedBySimplify");
        zone_ps = rmholes(polyshape(east_rings, north_rings));
        if buffer_total_m > 0
            % Round joints: the true standoff distance. rev2 used miter
            % joints, which push sharp corners out past the convex fit's
            % tangent lines, so the two candidates could not share a target.
            target_ps = rmholes(polybuffer(zone_ps, buffer_total_m, JointType="round"));
        else
            target_ps = zone_ps;
        end
        warning(warn_state);
        [target_x, target_y] = boundary(target_ps);
    end
    do_refine = options.Refine && has_area && options.Shape == "concave";

    % Candidate 1: staged concave fit (concave shape only).
    cand = {};
    if options.Shape == "concave" && has_area
        ring = enclosing_concave_staged(target_ps, num_pts, do_refine, target_x, target_y);
        if isempty(ring)
            warning("enclosing_polyshape_rev3:convexFallback", ...
                "%s (row %d): outline is not a single ring; using the convex fit only.", poly_name(k), k);
        else
            cand{end+1} = ring; %#ok<AGROW> at most two candidates
        end
    end

    % Candidate 2: convex fit. Coarse rotation grid, then fminbnd (area vs.
    % rotation has local minima).
    sector = 2*pi/num_pts;
    area_fcn = @(phi) polyarea_of(enclosing_ngon(hull_xy, phi, num_pts, buffer_total_m));
    phi_grid = linspace(0, sector, 73);
    phi_grid(end) = [];
    grid_area = arrayfun(area_fcn, phi_grid);
    [~, best] = min(grid_area);
    step = phi_grid(2) - phi_grid(1);
    phi_best = fminbnd(area_fcn, phi_grid(best) - step, phi_grid(best) + step);
    ring = restore_vertex_count(enclosing_ngon(hull_xy, phi_best, num_pts, buffer_total_m), num_pts, max_width_m);
    if do_refine
        ring = refine_ngon(ring, target_x, target_y);
    end
    cand{end+1} = ring; %#ok<AGROW> at most two candidates

    cand_area = cellfun(@polyarea_of, cand);
    [~, best_cand] = min(cand_area);
    ngon_xy = cand{best_cand};

    % Fail loudly if the result does not contain the zone. With zero buffer,
    % zone vertices lie on the 10-gon's edges, where inpolygon's exact
    % on-edge test fails by round-off, so zones with area use a relative
    % area tolerance instead (same test as enclosing_concave's fail-safe).
    if has_area
        missing_area = area(subtract(zone_ps, polyshape(ngon_xy, KeepCollinearPoints=true)));
        is_enclosed = missing_area <= 1e-9 * area(zone_ps);
    else
        [in_ngon, on_ngon] = inpolygon(east, north, ngon_xy(:,1), ngon_xy(:,2));
        is_enclosed = all(in_ngon | on_ngon);
    end
    if ~is_enclosed
        error("enclosing_polyshape_rev3:notEnclosed", ...
            "Enclosing polygon for %s does not contain all vertices.", poly_name(k));
    end

    p_lon = lon0 + ngon_xy(:,1) / m_per_deg_lon;
    p_lat = lat0 + ngon_xy(:,2) / m_per_deg;
    poly_out(k) = polyshape(p_lon, p_lat, KeepCollinearPoints=true);
    if poly_out(k).NumRegions ~= 1 || size(poly_out(k).Vertices, 1) ~= num_pts
        error("enclosing_polyshape_rev3:vertexCount", ...
            "%s (row %d): enclosing polyshape has %d vertices and %d regions; expected %d and 1.", ...
            poly_name(k), k, size(poly_out(k).Vertices, 1), poly_out(k).NumRegions, num_pts);
    end
end

enclosing_table = table(poly_name, poly_out, VariableNames=["Name", "Polyshape"]);
end

function ring_xy = enclosing_concave_staged(target_ps, num_pts, do_refine, target_x, target_y)
% Concave enclosing ring with exactly num_pts vertices, or [] when the
% outline is not one ring. rev3: reduce in stages (2*num_pts, then
% num_pts) and refine after each stage, so the area-reducing vertex moves
% can work with spare vertices before the final count.
ring_xy = [];
if target_ps.NumRegions ~= 1
    return
end
[bx, by] = boundary(target_ps);
keep = ~isnan(bx);
v = [bx(keep), by(keep)];
if isequal(v(1, :), v(end, :))
    v(end, :) = [];
end
[vx, vy] = poly2ccw(v(:, 1), v(:, 2));
v = [vx, vy];
stages = [2*num_pts, num_pts];
for target = stages
    if size(v, 1) > target
        v = reduce_ring(v, target);
        if isempty(v)
            return
        end
    end
    if do_refine
        v = refine_ngon(v, target_x, target_y);
    end
end
% Fewer vertices than requested (a simple shape): split the longest edges.
v = restore_vertex_count(v, num_pts, 0);
% Fail-safe: the ring must contain the outline.
warn_state = warning("off", "MATLAB:polyshape:repairedBySimplify");
missing = area(subtract(target_ps, polyshape(v, KeepCollinearPoints=true)));
warning(warn_state);
if ~is_simple_ring(v) || missing > 1e-9 * area(target_ps)
    return
end
ring_xy = v;
end

function v = reduce_ring(v, num_pts)
% From kml_enclosing_points_rev8 (enclosing_concave). Reduces ring v to
% num_pts vertices with steps that only add area, so the ring still
% contains what it contained; returns [] when no step keeps it simple.
% reducepoly (Image Processing, not installed) and reducem simplify by
% distance and can cut inward, so the reduction is custom:
%   - remove a reflex vertex (the chord lies outside), or
%   - collapse an edge b-c by extending its neighbor edges a-b and d-c to
%     their intersection p (adds triangle b-p-c outside the edge).
% Each step takes the smallest added area that keeps the ring simple.
warn_state = warning("off", "MATLAB:polyshape:repairedBySimplify");
restore_warn = onCleanup(@() warning(warn_state));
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
        v = [];
        return
    end
end
end

function v = restore_vertex_count(v, num_pts, scale)
% Drops repeated vertices (a zero-buffer convex fit repeats a sharp corner
% that several sides pass through), then splits the longest edges until
% the ring has num_pts vertices. The shape does not change.
if scale > 0
    seg = vecnorm(circshift(v, -1) - v, 2, 2);
    v = v(seg > 1e-9 * scale, :);
end
while size(v, 1) < num_pts
    edge_len = vecnorm(circshift(v, -1) - v, 2, 2);
    [~, i] = max(edge_len);
    mid = (v(i, :) + v(mod(i, size(v, 1)) + 1, :)) / 2;
    v = [v(1:i, :); mid; v(i+1:end, :)];
end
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

function v = refine_ngon(v, zone_x, zone_y, options)
% Shrink an enclosing ring by moving one vertex at a time. Takes an N-by-2 ring v (no
%   repeated closing vertex) that contains the zone whose outer boundaries
%   are zone_x, zone_y (NaN-separated rings, holes removed) and returns a
%   ring with the same N vertices and smaller or equal area that still
%   contains the zone.
%
%   Custom: no built-in minimizes the area of a fixed-vertex-count
%   enclosing polygon (Optimization Toolbox is not installed, and its
%   solvers would need a smooth containment constraint anyway). Area is
%   linear in each vertex, so for one vertex at a time the best move is a
%   line search: for each of NumDirections directions that reduce area,
%   bisect for the longest step that keeps the ring simple and the zone
%   inside, and take the direction with the largest area reduction.
%   Sweeps over all vertices repeat until the area stops improving.
%
%   Containment test: every zone vertex is in or on the ring, no ring edge
%   properly crosses a zone edge, and no ring vertex is strictly inside the
%   zone. Only the two ring edges at the moved vertex are tested for
%   crossings, so each test is fast.

arguments
    v (:,2) double
    zone_x (:,1) double
    zone_y (:,1) double
    options.NumDirections (1,1) double {mustBeInteger, mustBePositive} = 16
    options.MaxSweeps (1,1) double {mustBeInteger, mustBePositive} = 200
    options.RelTol (1,1) double {mustBePositive} = 1e-5
    options.BisectSteps (1,1) double {mustBeInteger, mustBePositive} = 22
end

n = size(v, 1);
if polyarea(v(:,1), v(:,2)) < 0 || ~is_ccw(v)
    v = flipud(v);
end
pts_ok = ~isnan(zone_x);
zone_px = zone_x(pts_ok);
zone_py = zone_y(pts_ok);
scale = max(max(zone_px) - min(zone_px), max(zone_py) - min(zone_py));
tol = 1e-9 * scale;   % round-off allowance for points on an edge
% Zone edges (consecutive points within each NaN-separated ring).
seg_a = [zone_x(1:end-1), zone_y(1:end-1)];
seg_b = [zone_x(2:end), zone_y(2:end)];
seg_ok = all(~isnan([seg_a, seg_b]), 2);
zone_seg_a = seg_a(seg_ok, :);
zone_seg_b = seg_b(seg_ok, :);
ang = (0:options.NumDirections-1)' * 2*pi / options.NumDirections;
dirs = [cos(ang), sin(ang)];

if ~is_feasible(v, (1:n)')
    return   % not a valid start (should not happen); leave the ring as is
end

area_now = polyarea(v(:,1), v(:,2));
for sweep = 1:options.MaxSweeps
    area_start = area_now;
    for i = 1:n
        a = v(mod(i-2, n) + 1, :);
        c = v(mod(i, n) + 1, :);
        grad = 0.5 * [c(2) - a(2), a(1) - c(1)];   % dArea/dv_i for a ccw ring
        rate = dirs * grad';                       % area change per unit step
        best_gain = 0;
        best_pt = [];
        for d = find(rate < 0)'
            % Bisect for the longest feasible step along dirs(d,:).
            lo = 0;
            hi = scale;
            for b = 1:options.BisectSteps
                mid = (lo + hi) / 2;
                trial = v;
                trial(i, :) = v(i, :) + mid * dirs(d, :);
                if is_feasible(trial, [mod(i-2, n) + 1; i])
                    lo = mid;
                else
                    hi = mid;
                end
            end
            gain = -lo * rate(d);
            if gain > best_gain
                best_gain = gain;
                best_pt = v(i, :) + lo * dirs(d, :);
            end
        end
        if ~isempty(best_pt)
            v(i, :) = best_pt;
        end
    end
    area_now = polyarea(v(:,1), v(:,2));
    if area_start - area_now <= options.RelTol * area_start
        break
    end
end

    function ok = is_feasible(ring, edge_idx)
        % inpolygon's on-edge test is exact, so points that lie on an edge
        % up to round-off (zero buffer puts zone vertices on ring edges)
        % are accepted when within tol of the other boundary. edge_idx
        % lists the ring edges (edge j runs from vertex j to j+1) to test
        % for crossings; only the two edges at a moved vertex change.
        ok = is_ccw(ring) && is_simple(ring, tol);
        if ~ok
            return
        end
        nxt = mod(edge_idx, size(ring, 1)) + 1;
        if edges_cross(ring(edge_idx, :), ring(nxt, :), zone_seg_a, zone_seg_b, tol)
            ok = false;
            return
        end
        [in_r, on_r] = inpolygon(zone_px, zone_py, ring(:,1), ring(:,2));
        out_idx = find(~(in_r | on_r));
        if ~isempty(out_idx) && ...
                max(dist_to_segments([zone_px(out_idx), zone_py(out_idx)], ring, circshift(ring, -1))) > tol
            ok = false;
            return
        end
        [in_z, on_z] = inpolygon(ring(:,1), ring(:,2), zone_x, zone_y);
        in_idx = find(in_z & ~on_z);
        if ~isempty(in_idx)
            ok = max(dist_to_segments(ring(in_idx, :), zone_seg_a, zone_seg_b)) <= tol;
        end
    end
end

function tf = edges_cross(p, q, a, b, tol)
% True when any segment p(i,:)-q(i,:) properly crosses any segment
% a(j,:)-b(j,:): each segment's endpoints lie on opposite sides of the
% other's line by more than tol (signed distances), so touching within
% round-off does not count. Custom: no built-in segment-intersection test
% in base MATLAB (polyxpoly is Mapping but returns points, not a fast
% yes/no over thousands of pairs).
pq_x = q(:,1) - p(:,1);
pq_y = q(:,2) - p(:,2);
pq_len = max(hypot(pq_x, pq_y), eps);
ab_x = (b(:,1) - a(:,1))';
ab_y = (b(:,2) - a(:,2))';
ab_len = max(hypot(ab_x, ab_y), eps);
% Signed distance of a and b from each line p-q (rows: ring edges).
da = (pq_x .* (a(:,2)' - p(:,2)) - pq_y .* (a(:,1)' - p(:,1))) ./ pq_len;
db = (pq_x .* (b(:,2)' - p(:,2)) - pq_y .* (b(:,1)' - p(:,1))) ./ pq_len;
% Signed distance of p and q from each line a-b.
dp = (ab_x .* (p(:,2) - a(:,2)') - ab_y .* (p(:,1) - a(:,1)')) ./ ab_len;
dq = (ab_x .* (q(:,2) - a(:,2)') - ab_y .* (q(:,1) - a(:,1)')) ./ ab_len;
tf = any((da > tol & db < -tol) | (da < -tol & db > tol), "all") && ...
     any(((da > tol & db < -tol) | (da < -tol & db > tol)) & ...
         ((dp > tol & dq < -tol) | (dp < -tol & dq > tol)), "all");
end

function d = dist_to_segments(pts, seg_a, seg_b)
% Distance from each point to the nearest segment seg_a(j,:)-seg_b(j,:).
% Custom: base MATLAB has no point-to-segment distance; implicit expansion
% over points x segments.
ab_x = (seg_b(:,1) - seg_a(:,1))';
ab_y = (seg_b(:,2) - seg_a(:,2))';
len2 = ab_x.^2 + ab_y.^2;
len2(len2 == 0) = 1;
ap_x = pts(:,1) - seg_a(:,1)';
ap_y = pts(:,2) - seg_a(:,2)';
t = min(max((ap_x .* ab_x + ap_y .* ab_y) ./ len2, 0), 1);
d = min(hypot(ap_x - t .* ab_x, ap_y - t .* ab_y), [], 2);
end

function ok = is_ccw(ring)
x = ring(:,1);
y = ring(:,2);
ok = sum(x .* circshift(y, -1) - circshift(x, -1) .* y) > 0;
end

function ok = is_simple(ring, tol)
% Custom: true when the ring is simple. Non-adjacent edges must not touch
% or overlap (within tol), adjacent edges must not fold back on each other,
% and no edge may have zero length. Touching and folding must be rejected:
% a ring that runs out and back along a line has zero shoelace area there,
% so the area-reducing moves would otherwise exploit it. polyshape-based
% checks cost ~0.3 ms per call; this vectorized test is the inner loop of
% the line search.
n = size(ring, 1);
p = ring;
q = circshift(ring, -1);
e = q - p;
len = hypot(e(:,1), e(:,2));
if any(len <= tol)
    ok = false;
    return
end
% Adjacent edges: edge i-1 then edge i fold back when they are collinear
% and point in opposite directions.
e_prev = circshift(e, 1);
cross_adj = e_prev(:,1) .* e(:,2) - e_prev(:,2) .* e(:,1);
dot_adj = sum(e_prev .* e, 2);
if any(abs(cross_adj) <= tol * len & dot_adj < 0)
    ok = false;
    return
end
[I, J] = meshgrid(1:n, 1:n);
pair = J > I + 1 & ~(I == 1 & J == n);   % non-adjacent edge pairs
I = I(pair);
J = J(pair);
% Signed distances of edge J's endpoints from line I, and vice versa.
sd = @(a, d, l, c) (d(:,1) .* (c(:,2) - a(:,2)) - d(:,2) .* (c(:,1) - a(:,1))) ./ l;
dpj = sd(p(I,:), e(I,:), len(I), p(J,:));
dqj = sd(p(I,:), e(I,:), len(I), q(J,:));
dpi = sd(p(J,:), e(J,:), len(J), p(I,:));
dqi = sd(p(J,:), e(J,:), len(J), q(I,:));
sep = (dpj > tol & dqj > tol) | (dpj < -tol & dqj < -tol) | ...
      (dpi > tol & dqi > tol) | (dpi < -tol & dqi < -tol);
cand = ~sep;
if ~any(cand)
    ok = true;
    return
end
% Candidates that are not collinear intersect or touch.
collinear = abs(dpj) <= tol & abs(dqj) <= tol & abs(dpi) <= tol & abs(dqi) <= tol;
if any(cand & ~collinear)
    ok = false;
    return
end
% Collinear candidates: reject when their projections on line I overlap.
k = find(cand & collinear);
u = e(I(k),:) ./ len(I(k));
t1 = sum((p(J(k),:) - p(I(k),:)) .* u, 2);
t2 = sum((q(J(k),:) - p(I(k),:)) .* u, 2);
ok = ~any(max(min(t1, t2), 0) <= min(max(t1, t2), len(I(k))) + tol);
end
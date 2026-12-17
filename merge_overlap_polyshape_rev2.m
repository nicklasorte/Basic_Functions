function merged_table = merge_overlap_polyshape_rev2(poly_table, options)
%MERGE_OVERLAP_POLYSHAPE_REV2 Merge polyshapes that share a site name.
%
%   merged_table = merge_overlap_polyshape_rev2(poly_table) takes the table
%   from kml2polyshape_rev1 (variables Name and Polyshape) and unions every
%   polygon that has the same site name, whether or not the polygons overlap.
%   For example, all WahiawaHIUSN zones (NAVIFOR and USSFSpOC) become one
%   row, as do Eareckson1/Eareckson2, Schriever1/Schriever2, and all
%   FortMeadeMDUSA zones.
%
%   Name-value options:
%     NameMatch - how names are reduced to a key before matching:
%       "site" (default) - remove every digit and every parenthetical.
%                          "FortMeadeMDUSA(NETCOM)43" and
%                          "FortMeadeMDUSA(SpaceForce)42" match, and so do
%                          "Eareckson1ASAKUSAF(ACC)12" and "Eareckson2...13".
%       "base"           - remove the trailing ID number only.
%                          "WahiawaHIUSN(NAVIFOR)2" and "...(NAVIFOR)30"
%                          match; "(NAVIFOR)" and "(USSFSpOC)" do not.
%     RequireOverlap - false (default) merges every polygon with the same
%                      key. true merges only polygons that also overlap,
%                      directly or through a chain (A-B, B-C -> A, B, C);
%                      edge-only contact does not count as overlap.
%
%   A merged polyshape can have several disjoint regions when its source
%   polygons do not overlap; check NumRegions.
%
%   merged_table variables:
%     Name        - original name for an unmerged polygon; name key for a
%                   merged group
%     Polyshape   - polyshape (union of the group)
%     NumMerged   - number of input polygons in the row
%     SourceNames - input names joined with "; "
%     SourceIdx   - cell of input row indices into poly_table

arguments
    poly_table table
    options.NameMatch (1,1) string {mustBeMember(options.NameMatch, ["base", "site"])} = "site"
    options.RequireOverlap (1,1) logical = false
end

if ~all(ismember(["Name", "Polyshape"], poly_table.Properties.VariableNames))
    error("merge_overlap_polyshape_rev2:badTable", ...
        "poly_table must have variables Name and Polyshape (output of kml2polyshape_rev1).");
end

poly_names = string(poly_table.Name);
poly_array = poly_table.Polyshape;
num_poly = numel(poly_array);

% Name key for matching.
switch options.NameMatch
    case "base"
        name_key = regexprep(poly_names, "\d+$", "");
    case "site"
        name_key = regexprep(poly_names, "\([^)]*\)|\d", "");
end

same_key = name_key == name_key.';
if options.RequireOverlap
    % Built-in pairwise overlap matrix (edge-only contact returns false).
    link_matrix = same_key & overlaps(poly_array);
else
    link_matrix = same_key;
end

% graph/conncomp give transitive groups without a hand-written union-find.
merge_graph = graph(link_matrix, "omitselfloops");
group_id = conncomp(merge_graph).';

num_group = max(group_id);
out_name = strings(num_group, 1);
out_poly = repmat(polyshape, num_group, 1);
out_count = zeros(num_group, 1);
out_sources = strings(num_group, 1);
out_idx = cell(num_group, 1);

for g = 1:num_group
    member_idx = find(group_id == g);
    out_idx{g} = member_idx;
    out_count(g) = numel(member_idx);
    out_sources(g) = strjoin(poly_names(member_idx), "; ");
    if out_count(g) == 1
        out_name(g) = poly_names(member_idx);
        out_poly(g) = poly_array(member_idx);
    else
        out_name(g) = name_key(member_idx(1));
        out_poly(g) = union(poly_array(member_idx));
    end
end

merged_table = table(out_name, out_poly, out_count, out_sources, out_idx, ...
    VariableNames=["Name", "Polyshape", "NumMerged", "SourceNames", "SourceIdx"]);

% Keep input order: sort groups by their first source row.
[~, sort_order] = sort(cellfun(@min, out_idx));
merged_table = merged_table(sort_order, :);

if num_poly > 0 && sum(merged_table.NumMerged) ~= num_poly
    error("merge_overlap_polyshape_rev2:countMismatch", ...
        "Merged groups account for %d of %d input polygons.", sum(merged_table.NumMerged), num_poly);
end
end
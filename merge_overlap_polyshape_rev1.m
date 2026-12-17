function merged_table = merge_overlap_polyshape_rev1(poly_table, options)
%MERGE_OVERLAP_POLYSHAPE_REV1 Merge overlapping polyshapes that share a name key.
%
%   merged_table = merge_overlap_polyshape_rev1(poly_table) takes the table
%   from kml2polyshape_rev1 (variables Name and Polyshape) and unions
%   polygons that (1) have the same name key and (2) overlap, directly or
%   through a chain of overlaps (A overlaps B, B overlaps C -> A, B, C merge).
%   Polygons that only touch along an edge do not count as overlapping.
%
%   Name-value options:
%     NameMatch - how names are reduced to a key before matching:
%       "base" (default) - remove the trailing ID number only.
%                          "WahiawaHIUSN(NAVIFOR)2" and "...(NAVIFOR)30"
%                          match; "(NAVIFOR)" and "(USSFSpOC)" do not.
%       "site"           - remove every digit and every parenthetical.
%                          "FortDetrickMD(NETCOM)40" and
%                          "FortDetrickMD(USSFSpOC)39" match, and so do
%                          "Eareckson1ASAKUSAF(ACC)12" and "Eareckson2...13".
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
    options.NameMatch (1,1) string {mustBeMember(options.NameMatch, ["base", "site"])} = "base"
end

if ~all(ismember(["Name", "Polyshape"], poly_table.Properties.VariableNames))
    error("merge_overlap_polyshape_rev1:badTable", ...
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

% Built-in pairwise overlap matrix (edge-only contact returns false).
overlap_matrix = overlaps(poly_array);

% Edges only between polygons that overlap AND share a key; graph/conncomp
% then give transitive groups without a hand-written union-find.
same_key = name_key == name_key.';
merge_graph = graph(overlap_matrix & same_key, "omitselfloops");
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
    error("merge_overlap_polyshape_rev1:countMismatch", ...
        "Merged groups account for %d of %d input polygons.", sum(merged_table.NumMerged), num_poly);
end
end
function [tf_duplicate, dupRows, T_unique, tf_row] = findDuplicateCityState(app,T)
%FINDDUPLICATECITYSTATE Find duplicate city/state pairs in a two-column table.
%
%   [tf_duplicate, dupRows, T_unique, tf_row] = findDuplicateCityState(T)
%
%   Input:
%     T             Table or cell array. Column 1 is city, column 2 is
%                   state. Column names don't matter.
%
%   Output:
%     tf_duplicate  true if any city/state pair appears more than once.
%     dupRows       All rows that belong to a duplicate pair, including
%                   the first occurrence, grouped by pair.
%     T_unique      T with repeats removed. Keeps the first occurrence of
%                   each pair.
%     tf_row        Logical column vector, one element per row of T. true
%                   if that row's pair appears more than once.
%
%   Matching ignores case and leading/trailing whitespace.

    if istable(T)
        city  = string(T{:,1});
        state = string(T{:,2});
    elseif iscell(T)
        city  = string(T(:,1));
        state = string(T(:,2));
    else
        error('findDuplicateCityState:badInput', ...
            'Input must be a table or a cell array.');
    end

    % Build one normalized key per row
    key = lower(strtrim(city)) + "|" + lower(strtrim(state));

    % Count occurrences of each unique pair
    [~, firstIdx, idx] = unique(key, 'stable');
    counts = accumarray(idx, 1);

    % Flag every row whose pair appears more than once
    tf_row       = counts(idx) > 1;
    tf_duplicate = any(tf_row);

    % Duplicate rows, grouped by pair
    dupRows = T(tf_row, :);
    [~, order] = sort(key(tf_row));
    dupRows = dupRows(order, :);

    % De-duplicated output, first occurrence kept
    T_unique = T(firstIdx, :);

    if tf_duplicate
        fprintf('Found %d rows in %d duplicate city/state pairs.\n', ...
            nnz(tf_row), nnz(counts > 1));
    else
        disp('No duplicates found.')
    end
end
function coords = kml2cell(kmlFile)
'dont use'
% KML2CELL Read KML polygon coordinates.
% Output: N-by-2 cell array [Latitude, Longitude]

    GT = readgeotable(kmlFile);

    [lat, lon] = geoparts(GT.Shape(1));

    % Combine polygon parts
    lat = vertcat(lat{:});
    lon = vertcat(lon{:});

    % Remove NaN separators
    valid = isfinite(lat) & isfinite(lon);

    % Convert to cell array
    coords = num2cell([lat(valid), lon(valid)]);
end
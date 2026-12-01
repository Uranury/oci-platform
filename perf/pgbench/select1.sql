-- One round trip to the server and nothing else: measures the API VM ->
-- database VM hop (TLS, scram already done) without query cost.
SELECT 1;

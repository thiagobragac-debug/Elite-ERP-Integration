-- Remove os currais ZZ33 do CONF-07. Troque ROLLBACK por COMMIT para valer.
BEGIN;
DELETE FROM confinamento WHERE nome_curral LIKE 'ZZ33 Curral %';
SELECT count(*) restantes FROM confinamento WHERE nome_curral LIKE 'ZZ33 Curral %';
ROLLBACK;

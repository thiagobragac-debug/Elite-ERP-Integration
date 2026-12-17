-- PCT-40 INT-29b: funcoes novas deixam de nascer com EXECUTE para anon/PUBLIC.
-- Quem precisar de funcao publica faz GRANT EXECUTE ... TO anon de forma explicita e declara em docs/convencoes-de-migrations.md.
-- Ja aplicada no vivo em 17/12/2026 (ensaio: anon=f authenticated=t service_role=t postgres=t).
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE EXECUTE ON FUNCTIONS FROM anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

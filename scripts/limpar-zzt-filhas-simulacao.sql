-- Somente leitura: tabelas que referenciam animais (FK) e quantas linhas cada uma tem
-- para os animais ZZT soft-deletados do tenant Elite Agro.
DO $$
DECLARE
    r RECORD;
    v_n BIGINT;
    v_out TEXT := '';
BEGIN
    FOR r IN
        SELECT c.conrelid::regclass AS tabela,
               a.attname           AS coluna
          FROM pg_constraint c
          JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
         WHERE c.contype = 'f'
           AND c.confrelid = 'public.animais'::regclass
           AND array_length(c.conkey, 1) = 1
    LOOP
        EXECUTE format(
            'SELECT count(*) FROM %s t WHERE t.%I IN (SELECT id FROM public.animais WHERE tenant_id = %L AND deleted_at IS NOT NULL AND brinco LIKE %L)',
            r.tabela, r.coluna, '95f3aceb-a6ea-4654-b2c4-95e219f048d3', 'ZZT-%')
        INTO v_n;
        v_out := v_out || r.tabela || '.' || r.coluna || '=' || v_n || E'\n';
    END LOOP;
    RAISE EXCEPTION E'SIMULACAO (nada alterado):\n%', v_out;
END $$;

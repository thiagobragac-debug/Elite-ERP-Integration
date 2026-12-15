-- PCT-13 · REB-06 — O brinco de manejo volta a ficar livre quando o animal sai do rebanho.
--
-- Antes: único para sempre no cliente (vendido, morto e abatido seguravam o número; duas fazendas não podiam repetir).
-- Agora: único entre os animais VIVOS da mesma fazenda, sem diferenciar maiúsculas. O chip (RFID) continua único no cliente.
-- Idempotente. Aplicar com: npx supabase db query --linked -f <este arquivo>

-- Troca um trecho da definição VIVA da função (não do arquivo do repositório): falha se o trecho não aparecer o
-- número esperado de vezes e não faz nada se a marca já estiver lá (pode rodar de novo).
CREATE OR REPLACE FUNCTION pg_temp.pct13_troca(p_fn regprocedure, p_de text, p_para text, p_vezes int, p_marca text)
RETURNS void LANGUAGE plpgsql AS $h$
DECLARE v_def text := pg_get_functiondef(p_fn); v_n int;
BEGIN
  IF position(p_marca IN v_def) > 0 THEN RETURN; END IF;
  v_n := (length(v_def) - length(replace(v_def, p_de, ''))) / length(p_de);
  IF v_n <> p_vezes THEN
    RAISE EXCEPTION 'PCT-13: trecho encontrado % vez(es) em % (esperado %): %', v_n, p_fn, p_vezes, p_de;
  END IF;
  EXECUTE replace(v_def, p_de, p_para);
END $h$;

DO $$
DECLARE v_dup text;
BEGIN
  SELECT string_agg(b, ', ') INTO v_dup FROM (
    SELECT upper(btrim(brinco)) b FROM public.animais
     WHERE deleted_at IS NULL AND status IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO')
     GROUP BY tenant_id, COALESCE(fazenda_id, '00000000-0000-0000-0000-000000000000'::uuid), upper(btrim(brinco))
    HAVING count(*) > 1 LIMIT 20) d;
  IF v_dup IS NOT NULL THEN
    RAISE EXCEPTION 'Há brinco repetido entre animais vivos da mesma fazenda; corrija antes: %', v_dup;
  END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS ux_animais_brinco_rebanho_vivo
  ON public.animais (tenant_id, COALESCE(fazenda_id, '00000000-0000-0000-0000-000000000000'::uuid), upper(btrim(brinco)))
  WHERE deleted_at IS NULL AND status IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO');
DROP INDEX IF EXISTS public.ux_animais_tenant_brinco;

-- Brincos destes animais que já estão em uso por OUTRO animal vivo da fazenda informada (NULL = nenhum).
CREATE OR REPLACE FUNCTION public.fn_brincos_em_uso_na_fazenda(p_tenant_id uuid, p_animal_ids uuid[], p_fazenda_id uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT string_agg(DISTINCT a.brinco, ', ')
    FROM animais a
    JOIN animais v ON v.tenant_id = p_tenant_id AND v.fazenda_id = p_fazenda_id AND v.deleted_at IS NULL
                  AND v.status IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO')
                  AND upper(btrim(v.brinco)) = upper(btrim(a.brinco))
                  AND v.id <> ALL (p_animal_ids)
   WHERE a.tenant_id = p_tenant_id AND a.id = ANY (p_animal_ids);
$function$;
REVOKE ALL ON FUNCTION public.fn_brincos_em_uso_na_fazenda(uuid, uuid[], uuid) FROM PUBLIC, anon, authenticated;

-- Importação de rebanho: mesma regra.
SELECT pg_temp.pct13_troca('public.rpc_importar_animais(uuid,uuid,jsonb)'::regprocedure,
  'PARTITION BY btrim(x.brinco)', 'PARTITION BY upper(btrim(x.brinco))', 1, 'PARTITION BY upper(btrim(x.brinco))');
SELECT pg_temp.pct13_troca('public.rpc_importar_animais(uuid,uuid,jsonb)'::regprocedure,
  'Já existe um animal com este brinco no rebanho.', 'Já existe um animal vivo com este brinco nesta fazenda.', 1,
  'Já existe um animal vivo com este brinco nesta fazenda.');
SELECT pg_temp.pct13_troca('public.rpc_importar_animais(uuid,uuid,jsonb)'::regprocedure,
  'AND a.brinco = btrim(l.brinco))',
  '/*pct13-brinco*/ AND a.fazenda_id IS NOT DISTINCT FROM p_fazenda_id
                          AND a.status IN (''ATIVO'', ''QUARENTENA'', ''EM_EMBARQUE'', ''EM_TRANSITO'')
                          AND upper(btrim(a.brinco)) = upper(btrim(l.brinco)))', 1, '/*pct13-brinco*/');

-- Cria do parto: o brinco só está "em uso" se for de animal vivo da mesma fazenda. A própria cria (parto relançado)
-- continua sendo reconhecida primeiro.
SELECT pg_temp.pct13_troca('public.reproducao_criar_bezerro(uuid,uuid,jsonb,date)'::regprocedure,
  'WHERE tenant_id = p_tenant_id AND brinco = v_brinco AND deleted_at IS NULL',
  'WHERE /*pct13-brinco*/ tenant_id = p_tenant_id AND upper(btrim(brinco)) = upper(v_brinco) AND deleted_at IS NULL
       AND ((mae_brinco = v_mae.brinco AND data_nascimento = p_data AND origem = ''Nascimento na fazenda'')
            OR (fazenda_id IS NOT DISTINCT FROM v_mae.fazenda_id
                AND status IN (''ATIVO'', ''QUARENTENA'', ''EM_EMBARQUE'', ''EM_TRANSITO'')))
     ORDER BY (mae_brinco IS NOT DISTINCT FROM v_mae.brinco AND data_nascimento IS NOT DISTINCT FROM p_data) DESC', 1,
  '/*pct13-brinco*/');

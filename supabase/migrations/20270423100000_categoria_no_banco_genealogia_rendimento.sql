-- Lote 2 da análise de 22/12/2026 (A-02, E-03, B-17).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270423100000_categoria_no_banco_genealogia_rendimento.sql
-- NUNCA usar db push.
--
-- A-02: a categoria só existia na tela; importados ficavam sem categoria e ninguém a envelhecia.
--       A regra abaixo é a mesma de calculateAnimalCategory (src/utils/animalUtils.ts): mudou lá, mude aqui.
--       Categoria escolhida à mão (categoria_manual) ou fora da lista calculada não é tocada.
-- E-03: brinco da mãe/pai vira vínculo (mae_id/pai_id); bezerro ao pé entra em lote de um só sexo.
-- B-17: rendimento de abate agrupa pelo lote de origem (a baixa zera lote_id).

CREATE OR REPLACE FUNCTION public.fn_categoria_animal(
  p_sexo text, p_nascimento date, p_castrado boolean, p_partos integer, p_finalidade text,
  p_peso numeric, p_peso_boi_gordo numeric, p_idade_vaca numeric, p_em date)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public', 'pg_temp'
AS $fn$
  SELECT CASE
    WHEN upper(p_sexo) = 'M' THEN
      CASE
        WHEN i.meses IS NULL THEN CASE WHEN coalesce(p_peso, 0) >= p_peso_boi_gordo THEN 'Boi Gordo' END
        WHEN i.meses <= 12 THEN 'Bezerro'
        WHEN i.meses <= 24 THEN CASE WHEN coalesce(p_castrado, false) THEN 'Novilho' ELSE 'Garrote' END
        WHEN NOT coalesce(p_castrado, false) AND lower(coalesce(p_finalidade, '')) LIKE 'reprod%' THEN 'Touro'
        WHEN coalesce(p_peso, 0) >= p_peso_boi_gordo THEN 'Boi Gordo'
        ELSE 'Boi Magro'
      END
    WHEN upper(p_sexo) = 'F' THEN
      CASE
        WHEN coalesce(p_partos, 0) > 0 THEN 'Vaca'
        WHEN i.meses IS NULL THEN NULL
        WHEN i.meses > p_idade_vaca THEN 'Vaca'
        WHEN i.meses <= 12 THEN 'Bezerra'
        ELSE 'Novilha'
      END
  END
  FROM (SELECT CASE WHEN p_nascimento IS NOT NULL THEN nullif(greatest(0,
          (extract(year FROM age(p_em, p_nascimento)) * 12 + extract(month FROM age(p_em, p_nascimento)))::int), 0)
        END AS meses) i
$fn$;

CREATE OR REPLACE FUNCTION public.fn_categoria_calculavel(p_categoria text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $fn$
  SELECT coalesce(btrim(p_categoria), '') = ''
      OR btrim(p_categoria) IN ('Bezerro', 'Bezerra', 'Garrote', 'Novilho', 'Novilha', 'Vaca', 'Touro',
                                'Boi', 'Boi Magro', 'Boi Gordo')
$fn$;

-- Aplica a regra com os limites da fazenda do animal.
CREATE OR REPLACE FUNCTION public.fn_categoria_do_animal(a public.animais)
RETURNS text
LANGUAGE sql
STABLE
SET search_path TO 'public', 'pg_temp'
AS $fn$
  SELECT public.fn_categoria_animal(
    a.sexo, a.data_nascimento, a.castrado, a.numero_partos, a.finalidade,
    coalesce(nullif(a.peso_atual, 0), a.peso_inicial),
    public.fn_pecuaria_parametro(a.tenant_id, 'pesoBoiGordo', 200, 1500, 500, a.fazenda_id),
    public.fn_pecuaria_parametro(a.tenant_id, 'idadeVaca', 6, 120, 36, a.fazenda_id),
    (now() AT TIME ZONE 'America/Sao_Paulo')::date)
$fn$;

CREATE OR REPLACE FUNCTION public.trg_animal_categoria()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_calc text;
BEGIN
  IF coalesce(NEW.categoria_manual, false) OR NOT public.fn_categoria_calculavel(NEW.categoria) THEN
    RETURN NEW;
  END IF;
  v_calc := public.fn_categoria_do_animal(NEW);
  IF v_calc IS NOT NULL THEN
    NEW.categoria := v_calc;
  END IF;
  RETURN NEW;
END
$fn$;

DROP TRIGGER IF EXISTS trg_z_animal_categoria ON public.animais;
CREATE TRIGGER trg_z_animal_categoria
  BEFORE INSERT OR UPDATE OF sexo, data_nascimento, castrado, numero_partos, finalidade, peso_atual,
                             categoria, categoria_manual
  ON public.animais
  FOR EACH ROW EXECUTE FUNCTION public.trg_animal_categoria();

-- O aniversário não grava nada no animal: uma vez por dia quem mudou de faixa é atualizado.
CREATE OR REPLACE FUNCTION public.fn_atualizar_categorias()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_n integer;
BEGIN
  UPDATE public.animais a
     SET categoria = public.fn_categoria_do_animal(a)
   WHERE a.deleted_at IS NULL
     AND a.status IN ('ATIVO', 'QUARENTENA')
     AND NOT coalesce(a.categoria_manual, false)
     AND public.fn_categoria_calculavel(a.categoria)
     AND public.fn_categoria_do_animal(a) IS NOT NULL
     AND a.categoria IS DISTINCT FROM public.fn_categoria_do_animal(a);
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END
$fn$;
REVOKE ALL ON FUNCTION public.fn_atualizar_categorias() FROM PUBLIC, anon, authenticated;

SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'categoria-animal-diaria';
SELECT cron.schedule('categoria-animal-diaria', '20 6 * * *', 'select public.fn_atualizar_categorias()');

-- Preenche o que já existe.
SELECT public.fn_atualizar_categorias();

-- ── E-03: genealogia pelo brinco ────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.trg_animais_vincula_pais()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $fn$
BEGIN
  UPDATE public.animais f
     SET mae_id = m.id
    FROM public.animais m
   WHERE f.id IN (SELECT id FROM novos)
     AND f.mae_id IS NULL AND nullif(btrim(f.mae_brinco), '') IS NOT NULL
     AND m.tenant_id = f.tenant_id AND m.fazenda_id = f.fazenda_id AND m.deleted_at IS NULL
     AND m.sexo = 'F' AND m.id <> f.id AND btrim(m.brinco) = btrim(f.mae_brinco)
     AND m.status IN ('ATIVO', 'QUARENTENA');
  UPDATE public.animais f
     SET pai_id = p.id
    FROM public.animais p
   WHERE f.id IN (SELECT id FROM novos)
     AND f.pai_id IS NULL AND nullif(btrim(f.pai_brinco), '') IS NOT NULL
     AND p.tenant_id = f.tenant_id AND p.fazenda_id = f.fazenda_id AND p.deleted_at IS NULL
     AND p.sexo = 'M' AND p.id <> f.id AND btrim(p.brinco) = btrim(f.pai_brinco)
     AND p.status IN ('ATIVO', 'QUARENTENA');
  RETURN NULL;
END
$fn$;

-- AFTER por comando: na importação a mãe pode vir na mesma carga, depois da cria.
DROP TRIGGER IF EXISTS trg_animais_vincula_pais ON public.animais;
CREATE TRIGGER trg_animais_vincula_pais
  AFTER INSERT ON public.animais
  REFERENCING NEW TABLE AS novos
  FOR EACH STATEMENT EXECUTE FUNCTION public.trg_animais_vincula_pais();

-- Animais já cadastrados: só vincula quando o brinco identifica um único animal na fazenda.
UPDATE public.animais f
   SET mae_id = m.id
  FROM (SELECT tenant_id, fazenda_id, btrim(brinco) AS brinco, (array_agg(id))[1] AS id
          FROM public.animais WHERE deleted_at IS NULL AND sexo = 'F'
         GROUP BY 1, 2, 3 HAVING count(*) = 1) m
 WHERE f.mae_id IS NULL AND f.deleted_at IS NULL AND btrim(f.mae_brinco) = m.brinco
   AND m.tenant_id = f.tenant_id AND m.fazenda_id = f.fazenda_id AND m.id <> f.id;
UPDATE public.animais f
   SET pai_id = p.id
  FROM (SELECT tenant_id, fazenda_id, btrim(brinco) AS brinco, (array_agg(id))[1] AS id
          FROM public.animais WHERE deleted_at IS NULL AND sexo = 'M'
         GROUP BY 1, 2, 3 HAVING count(*) = 1) p
 WHERE f.pai_id IS NULL AND f.deleted_at IS NULL AND btrim(f.pai_brinco) = p.brinco
   AND p.tenant_id = f.tenant_id AND p.fazenda_id = f.fazenda_id AND p.id <> f.id;

-- Bezerro ao pé (menos de 8 meses, com mãe informada) não é barrado pelo sexo do lote.
DO $m$
DECLARE
  v_def  text := replace(pg_get_functiondef('public.rpc_importar_animais(uuid,uuid,jsonb)'::regprocedure), E'\r', '');
  v_velho text := $t$           AND upper(left(lt.sexo_permitido, 1)) <> upper(left(btrim(coalesce(l.sexo, '')), 1))$t$;
BEGIN
  IF v_def LIKE '%/*lote2-ao-pe*/%' THEN
    RETURN;
  END IF;
  IF position(v_velho IN v_def) = 0 THEN
    RAISE EXCEPTION 'rpc_importar_animais mudou: trecho do sexo do lote não encontrado.';
  END IF;
  EXECUTE replace(v_def, v_velho, v_velho || E'\n           AND NOT (nullif(btrim(l.mae_brinco), \'\') IS NOT NULL AND l.data_nascimento IS NOT NULL /*lote2-ao-pe*/\n                    AND l.data_nascimento > (now() AT TIME ZONE \'America/Sao_Paulo\')::date - interval \'8 months\')');
END
$m$;

-- ── B-17 ────────────────────────────────────────────────────────────────────
CREATE OR REPLACE VIEW public.vw_rendimento_abate WITH (security_invoker = true) AS
SELECT ra.tenant_id, ra.romaneio_id, r.codigo AS romaneio_codigo, r.acerto_data, ra.animal_id, a.brinco,
       coalesce(a.lote_id, a.lote_saida_id) AS lote_id, l.nome AS lote_nome, a.lote_compra_id,
       lc.fornecedor_id, p.nome AS fornecedor_nome,
       ra.peso_embarque, ra.peso_carcaca_kg, ra.rendimento_pct, ra.preco_arroba, ra.valor_bruto
  FROM public.romaneios_animais ra
  JOIN public.romaneios r ON r.id = ra.romaneio_id
  JOIN public.animais a ON a.id = ra.animal_id
  LEFT JOIN public.lotes l ON l.id = coalesce(a.lote_id, a.lote_saida_id)
  LEFT JOIN public.lotes_compra lc ON lc.id = a.lote_compra_id
  LEFT JOIN public.parceiros p ON p.id = lc.fornecedor_id
 WHERE ra.peso_carcaca_kg IS NOT NULL AND ra.rendimento_pct IS NOT NULL;
REVOKE ALL ON public.vw_rendimento_abate FROM PUBLIC, anon;
GRANT SELECT ON public.vw_rendimento_abate TO authenticated, service_role;

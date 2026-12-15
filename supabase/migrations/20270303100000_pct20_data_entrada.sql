-- PCT-20 / REB-05 — data de entrada do animal na fazenda.
--
-- Antes: não havia a coluna. A "entrada" era deduzida da compra ou do created_at; a importação falsificava
-- created_at com a data da pesagem e o cadastro manual gravava a pesagem de entrada com a data de hoje.
-- Fazenda que adota o sistema com o gado já no pasto não conseguia lançar pesagens antigas.
--
-- Agora: animais.data_entrada (date). Animal novo recebe a data sozinho (gatilho) quando o cliente não manda:
-- chegada/compra do lote de compra, nascimento (nascido na fazenda) ou o dia do cadastro. Os animais que
-- já existem ficam com a coluna vazia de propósito (um UPDATE em massa passaria pelo gatilho de auditoria
-- de todas as linhas de todas as empresas); todo leitor usa a mesma cadeia de COALESCE, na função
-- fn_data_entrada_animal, e a primeira edição ou pesagem passa a ler o valor gravado.
--
-- Também troca, por substituição de trechos da definição viva (falha se o trecho não existir):
--   * fn_valida_data_pesagem: a entrada lida é a data_entrada (a compra ainda vale: peso de origem);
--   * rpc_importar_animais: aceita data_entrada e castrado por linha e PARA de sobrescrever created_at.

ALTER TABLE public.animais ADD COLUMN IF NOT EXISTS data_entrada date;

COMMENT ON COLUMN public.animais.data_entrada IS
  'Data em que o animal passou a fazer parte do rebanho da fazenda (nascimento, chegada da compra ou adoção do sistema). Vazia nos animais anteriores ao PCT-20: leia por fn_data_entrada_animal.';

-- Só vale para dados novos: linhas antigas com entrada anterior ao nascimento não travam outras edições.
ALTER TABLE public.animais DROP CONSTRAINT IF EXISTS animais_data_entrada_apos_nascimento;
ALTER TABLE public.animais
  ADD CONSTRAINT animais_data_entrada_apos_nascimento
  CHECK (data_entrada IS NULL OR data_nascimento IS NULL OR data_entrada >= data_nascimento) NOT VALID;

-- Entrada efetiva de um animal, na mesma ordem para todo o sistema.
CREATE OR REPLACE FUNCTION public.fn_data_entrada_animal(p_animal_id uuid)
RETURNS date
LANGUAGE sql
STABLE
SET search_path TO 'public', 'pg_temp'
AS $fn$
  SELECT COALESCE(
           a.data_entrada,
           lc.data_chegada,
           lc.data_compra,
           CASE WHEN a.origem ILIKE 'nasc%' THEN a.data_nascimento END,
           (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date)
    FROM public.animais a
    LEFT JOIN public.lotes_compra lc ON lc.id = a.lote_compra_id
   WHERE a.id = p_animal_id
$fn$;

-- Padrão no INSERT e recusa de data futura.
CREATE OR REPLACE FUNCTION public.trg_animal_data_entrada()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
  IF TG_OP = 'INSERT' AND NEW.data_entrada IS NULL THEN
    SELECT COALESCE(
             lc.data_chegada,
             lc.data_compra,
             CASE WHEN NEW.origem ILIKE 'nasc%' THEN NEW.data_nascimento END,
             (COALESCE(NEW.created_at, now()) AT TIME ZONE 'America/Sao_Paulo')::date)
      INTO NEW.data_entrada
      FROM (SELECT 1) x
      LEFT JOIN public.lotes_compra lc ON lc.id = NEW.lote_compra_id;
    -- Entrada nunca antes do nascimento (compra lançada com nascimento estimado errado)
    IF NEW.data_nascimento IS NOT NULL AND NEW.data_entrada < NEW.data_nascimento THEN
      NEW.data_entrada := NEW.data_nascimento;
    END IF;
  END IF;

  -- Nascido na fazenda: a entrada acompanha a correção do nascimento (o parto grava a data real da cria
  -- depois do cadastro provisório). Animal comprado não: ali o CHECK recusa a incoerência.
  IF TG_OP = 'UPDATE' AND NEW.data_nascimento IS DISTINCT FROM OLD.data_nascimento
     AND NEW.data_nascimento IS NOT NULL AND NEW.origem ILIKE 'nasc%'
     AND NEW.data_entrada IS NOT DISTINCT FROM OLD.data_entrada
     AND NEW.data_entrada IS NOT NULL
     AND (NEW.data_entrada = OLD.data_nascimento OR NEW.data_entrada < NEW.data_nascimento) THEN
    NEW.data_entrada := NEW.data_nascimento;
  END IF;

  IF NEW.data_entrada IS NOT NULL AND NEW.data_entrada > v_hoje THEN
    RAISE EXCEPTION 'A data de entrada do animal (%) está no futuro. Informe hoje ou uma data passada.',
      to_char(NEW.data_entrada, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END
$fn$;

DROP TRIGGER IF EXISTS trg_animal_data_entrada ON public.animais;
CREATE TRIGGER trg_animal_data_entrada
  BEFORE INSERT OR UPDATE OF data_entrada, data_nascimento ON public.animais
  FOR EACH ROW EXECUTE FUNCTION public.trg_animal_data_entrada();

-- ── fn_valida_data_pesagem: lê a data de entrada ────────────────────────────
DO $m$
DECLARE
  v_def text := pg_get_functiondef('public.fn_valida_data_pesagem()'::regprocedure);
  v_velho text := $t$    SELECT COALESCE(lc.data_compra,
                    CASE WHEN a.origem = 'Nascimento na fazenda' THEN a.data_nascimento END,
                    (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date)
      INTO v_entrada$t$;
  v_novo text := $t$    SELECT COALESCE(LEAST(a.data_entrada, lc.data_compra),
                    lc.data_compra,
                    a.data_entrada,
                    CASE WHEN a.origem = 'Nascimento na fazenda' THEN a.data_nascimento END,
                    (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) /*pct20-entrada*/
      INTO v_entrada$t$;
BEGIN
  IF position(v_velho IN v_def) = 0 THEN
    RAISE EXCEPTION 'PCT-20: trecho de fn_valida_data_pesagem não encontrado (definição viva mudou).';
  END IF;
  EXECUTE replace(v_def, v_velho, v_novo);
END
$m$;

-- ── rpc_importar_animais: data_entrada e castrado por linha; created_at deixa de ser falsificado ──
DO $m$
DECLARE
  v_def text := pg_get_functiondef('public.rpc_importar_animais(uuid,uuid,jsonb)'::regprocedure);
  v_cols_velho text := 'valor_compra numeric, observacao text)';
  v_cols_novo  text := 'valor_compra numeric, observacao text, data_entrada date, castrado text)';
  v_val_velho text := $t$        SELECT l.linha, l.brinco, 'Data da pesagem anterior ao nascimento.'$t$;
  v_val_novo  text := $t$        SELECT l.linha, l.brinco, 'Data de entrada no futuro.'
          FROM l WHERE l.data_entrada > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Data de entrada anterior ao nascimento.'
          FROM l WHERE l.data_entrada IS NOT NULL AND l.data_nascimento IS NOT NULL
           AND l.data_entrada < l.data_nascimento
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem anterior à data de entrada.'
          FROM l WHERE l.data_entrada IS NOT NULL AND l.data_pesagem IS NOT NULL
           AND l.data_pesagem < l.data_entrada
        UNION ALL
        SELECT l.linha, l.brinco, 'Fêmea não pode ser marcada como castrada.'
          FROM l WHERE upper(btrim(coalesce(l.castrado, ''))) IN ('S', 'SIM', '1', 'TRUE')
           AND upper(btrim(coalesce(l.sexo, ''))) = 'F'
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem anterior ao nascimento.'$t$;
  v_cre_velho text := $t$            v_created := CASE
                           WHEN r.peso_atual IS NOT NULL AND r.data_pesagem IS NOT NULL
                             THEN (r.data_pesagem::timestamp AT TIME ZONE 'America/Sao_Paulo')
                           ELSE now()
                         END;$t$;
  v_cre_novo  text := $t$            v_created := now(); /*pct20-entrada: created_at não é mais falsificado*/$t$;
  v_col_ins_velho text := $t$especie_id, aptidao_id, created_at)$t$;
  v_col_ins_novo  text := $t$especie_id, aptidao_id, created_at, data_entrada, castrado)$t$;
  v_val_ins_velho text := $t$'ATIVO', 'bovino', 'corte', v_created)$t$;
  v_val_ins_novo  text := $t$'ATIVO', 'bovino', 'corte', v_created,
                 coalesce(r.data_entrada,
                          CASE WHEN upper(coalesce(r.origem, '')) LIKE 'NASC%' THEN r.data_nascimento END,
                          r.data_pesagem, v_hoje),
                 upper(btrim(coalesce(r.castrado, ''))) IN ('S', 'SIM', '1', 'TRUE'))$t$;
BEGIN
  IF position(v_cols_velho IN v_def) = 0 OR position(v_val_velho IN v_def) = 0
     OR position(v_cre_velho IN v_def) = 0 OR position(v_col_ins_velho IN v_def) = 0
     OR position(v_val_ins_velho IN v_def) = 0 THEN
    RAISE EXCEPTION 'PCT-20: trecho de rpc_importar_animais não encontrado (definição viva mudou).';
  END IF;
  v_def := replace(v_def, v_cols_velho, v_cols_novo);
  v_def := replace(v_def, v_val_velho, v_val_novo);
  v_def := replace(v_def, v_cre_velho, v_cre_novo);
  v_def := replace(v_def, v_col_ins_velho, v_col_ins_novo);
  v_def := replace(v_def, v_val_ins_velho, v_val_ins_novo);
  EXECUTE v_def;
END
$m$;

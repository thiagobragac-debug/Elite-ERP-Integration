-- PCT-31 (REB-21, REB-24, REB-25, REB-33, REB-34, REB-35, REB-41): colunas novas do rebanho, pasto e pesagem.
-- Só ADD COLUMN IF NOT EXISTS, índice e gatilho de pesagem. Nenhuma função existente é recriada aqui.

-- REB-21: origem rastreável do animal cadastrado à mão (fornecedor, nota e doador deixam de ser descartados)
ALTER TABLE public.animais
  ADD COLUMN IF NOT EXISTS fornecedor_id uuid REFERENCES public.parceiros(id),
  ADD COLUMN IF NOT EXISTS origem_documento text,
  ADD COLUMN IF NOT EXISTS origem_parceiro_nome text;

-- REB-24: genealogia vinculada (mãe/pai são animais; touro de fora ou sêmen vai como nome)
ALTER TABLE public.animais
  ADD COLUMN IF NOT EXISTS mae_id uuid REFERENCES public.animais(id),
  ADD COLUMN IF NOT EXISTS pai_id uuid REFERENCES public.animais(id),
  ADD COLUMN IF NOT EXISTS pai_nome_externo text;

-- REB-25: identificação oficial (SISBOV/PNIB) separada do brinco de manejo e do chip
ALTER TABLE public.animais
  ADD COLUMN IF NOT EXISTS id_oficial text,
  ADD COLUMN IF NOT EXISTS id_oficial_tipo text,
  ADD COLUMN IF NOT EXISTS id_oficial_data date,
  ADD COLUMN IF NOT EXISTS foto_url text;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_animais_id_oficial_tipo') THEN
    ALTER TABLE public.animais ADD CONSTRAINT chk_animais_id_oficial_tipo
      CHECK (id_oficial_tipo IS NULL OR id_oficial_tipo IN ('SISBOV', 'PNIB', 'OUTRO'));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_animais_genealogia_propria') THEN
    ALTER TABLE public.animais ADD CONSTRAINT chk_animais_genealogia_propria
      CHECK (mae_id IS DISTINCT FROM id AND pai_id IS DISTINCT FROM id);
  END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS ux_animais_tenant_id_oficial
  ON public.animais (tenant_id, btrim(id_oficial))
  WHERE id_oficial IS NOT NULL AND btrim(id_oficial) <> '' AND deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS ix_animais_mae_id ON public.animais (mae_id) WHERE mae_id IS NOT NULL;

-- Backfill da genealogia: só quando existe exatamente um candidato do sexo certo no tenant
UPDATE public.animais f
   SET mae_id = c.id
  FROM (
    SELECT f2.id AS filho,
           (array_agg(m.id))[1] AS id,
           count(*) AS n
      FROM public.animais f2
      JOIN public.animais m
        ON m.tenant_id = f2.tenant_id AND m.deleted_at IS NULL AND m.sexo = 'F'
       AND m.id <> f2.id AND upper(btrim(m.brinco)) = upper(btrim(f2.mae_brinco))
     WHERE f2.mae_id IS NULL AND f2.deleted_at IS NULL AND btrim(coalesce(f2.mae_brinco, '')) <> ''
     GROUP BY f2.id
  ) c
 WHERE f.id = c.filho AND c.n = 1;

UPDATE public.animais f
   SET pai_id = c.id
  FROM (
    SELECT f2.id AS filho,
           (array_agg(m.id))[1] AS id,
           count(*) AS n
      FROM public.animais f2
      JOIN public.animais m
        ON m.tenant_id = f2.tenant_id AND m.deleted_at IS NULL AND m.sexo = 'M'
       AND m.id <> f2.id AND upper(btrim(m.brinco)) = upper(btrim(f2.pai_brinco))
     WHERE f2.pai_id IS NULL AND f2.deleted_at IS NULL AND btrim(coalesce(f2.pai_brinco, '')) <> ''
     GROUP BY f2.id
  ) c
 WHERE f.id = c.filho AND c.n = 1;

-- REB-35: peso de desmama (a data já existe em animais.data_desmama)
ALTER TABLE public.animais ADD COLUMN IF NOT EXISTS peso_desmama_kg numeric;

-- REB-33: adubação só alerta o pasto que tem intervalo definido; REB-41: data de formação do pasto
ALTER TABLE public.pastos
  ADD COLUMN IF NOT EXISTS intervalo_adubacao_dias integer,
  ADD COLUMN IF NOT EXISTS data_formacao date;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_pastos_intervalo_adubacao') THEN
    ALTER TABLE public.pastos ADD CONSTRAINT chk_pastos_intervalo_adubacao
      CHECK (intervalo_adubacao_dias IS NULL OR intervalo_adubacao_dias BETWEEN 7 AND 1095);
  END IF;
END $$;

-- REB-34: tipo, jejum, lote do dia e origem da leitura na pesagem
ALTER TABLE public.pesagens
  ADD COLUMN IF NOT EXISTS tipo text NOT NULL DEFAULT 'ROTINA',
  ADD COLUMN IF NOT EXISTS em_jejum boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS lote_id uuid REFERENCES public.lotes(id),
  ADD COLUMN IF NOT EXISTS origem text NOT NULL DEFAULT 'MANUAL';
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_pesagens_tipo') THEN
    ALTER TABLE public.pesagens ADD CONSTRAINT chk_pesagens_tipo
      CHECK (tipo IN ('ENTRADA', 'ROTINA', 'DESMAMA', 'SOBREANO', 'SAIDA'));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_pesagens_origem') THEN
    ALTER TABLE public.pesagens ADD CONSTRAINT chk_pesagens_origem
      CHECK (origem IN ('MANUAL', 'BALANCA', 'IMPORTACAO'));
  END IF;
END $$;
CREATE INDEX IF NOT EXISTS ix_pesagens_lote_id ON public.pesagens (lote_id) WHERE lote_id IS NOT NULL;

-- Lote em que o animal estava na data da pesagem (histórico de movimentação; sem histórico, o lote atual)
CREATE OR REPLACE FUNCTION public.fn_lote_do_animal_na_data(p_animal_id uuid, p_data date)
 RETURNS uuid
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  SELECT COALESCE(
    (SELECT h.lote_destino_id FROM public.historico_movimentacao_animal h
      WHERE h.animal_id = p_animal_id AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date <= p_data
      ORDER BY h.data_movimentacao DESC LIMIT 1),
    (SELECT h.lote_origem_id FROM public.historico_movimentacao_animal h
      WHERE h.animal_id = p_animal_id AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date > p_data
      ORDER BY h.data_movimentacao ASC LIMIT 1),
    (SELECT a.lote_id FROM public.animais a WHERE a.id = p_animal_id)
  );
$function$;
REVOKE ALL ON FUNCTION public.fn_lote_do_animal_na_data(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_lote_do_animal_na_data(uuid, date) TO authenticated;

CREATE OR REPLACE FUNCTION public.trg_pesagem_lote_do_dia()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.lote_id IS NULL THEN
    NEW.lote_id := public.fn_lote_do_animal_na_data(NEW.animal_id, NEW.data_pesagem);
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.trg_pesagem_lote_do_dia() FROM PUBLIC, anon;

DROP TRIGGER IF EXISTS trg_pesagem_lote_do_dia ON public.pesagens;
CREATE TRIGGER trg_pesagem_lote_do_dia
  BEFORE INSERT ON public.pesagens
  FOR EACH ROW EXECUTE FUNCTION public.trg_pesagem_lote_do_dia();

-- Backfill do lote das pesagens existentes (pelo histórico; sem histórico, lote atual)
-- (gatilhos de usuário desligados só durante o backfill: é cópia de dado, não uma pesagem nova)
ALTER TABLE public.pesagens DISABLE TRIGGER USER;
UPDATE public.pesagens p
   SET lote_id = public.fn_lote_do_animal_na_data(p.animal_id, p.data_pesagem)
 WHERE p.lote_id IS NULL;
ALTER TABLE public.pesagens ENABLE TRIGGER USER;

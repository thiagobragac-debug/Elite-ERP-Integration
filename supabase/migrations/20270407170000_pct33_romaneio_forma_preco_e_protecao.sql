-- ROM-13 (persistência): romaneios.forma_preco (ARROBA/KG/CABECA/TOTAL) e preco_negociado (valor na unidade negociada).
-- ROM-14: (1) update_romaneio_dados passa a gravar fazenda_destino_id (valida tenant e ≠ origem; só em transferência);
--         (2) gatilho recusa UPDATE direto (papel authenticated/anon) nas colunas que só as RPCs mudam.
--     As RPCs são SECURITY DEFINER (current_user = dono) e continuam livres. Troca de texto contada, md5 conferido.
ALTER TABLE public.romaneios ADD COLUMN IF NOT EXISTS forma_preco text;
ALTER TABLE public.romaneios ADD COLUMN IF NOT EXISTS preco_negociado numeric;
DO $c$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'romaneios_forma_preco_check') THEN
    ALTER TABLE public.romaneios ADD CONSTRAINT romaneios_forma_preco_check CHECK (forma_preco IS NULL OR forma_preco IN ('ARROBA','KG','CABECA','TOTAL'));
  END IF;
END $c$;

DO $m$
DECLARE
  v_def text;
  v_n int;
BEGIN
  -- process_romaneio_embarque: grava forma_preco e preco_negociado
  v_def := pg_get_functiondef('public.process_romaneio_embarque(jsonb,uuid,uuid)'::regprocedure);
  IF md5(v_def) <> 'cdb5aa9da4d513b9f1f6399ae4f64e59' THEN
    RAISE EXCEPTION 'process_romaneio_embarque mudou desde o ensaio do ROM-13: refazer a partir da definição viva';
  END IF;
  v_n := (length(v_def) - length(replace(v_def, 'especie_id, aptidao_id, fazenda_destino_id, tipo_destino
    ) VALUES (', ''))) / length('especie_id, aptidao_id, fazenda_destino_id, tipo_destino
    ) VALUES (');
  IF v_n <> 1 OR (length(v_def) - length(replace(v_def, '        v_faz_destino,
        v_tipo_destino
    ) RETURNING id INTO v_romaneio_id;', ''))) / length('        v_faz_destino,
        v_tipo_destino
    ) RETURNING id INTO v_romaneio_id;') <> 1 THEN
    RAISE EXCEPTION 'trechos a trocar não são únicos em process_romaneio_embarque';
  END IF;
  v_def := replace(v_def, 'especie_id, aptidao_id, fazenda_destino_id, tipo_destino
    ) VALUES (', 'especie_id, aptidao_id, fazenda_destino_id, tipo_destino, forma_preco, preco_negociado
    ) VALUES (');
  v_def := replace(v_def, '        v_faz_destino,
        v_tipo_destino
    ) RETURNING id INTO v_romaneio_id;', '        v_faz_destino,
        v_tipo_destino,
        CASE WHEN upper(nullif(p_payload->>''forma_preco'', '''')) IN (''ARROBA'',''KG'',''CABECA'',''TOTAL'')
             THEN upper(p_payload->>''forma_preco'') END,
        nullif(p_payload->>''preco_negociado'', '''')::numeric
    ) RETURNING id INTO v_romaneio_id;');
  EXECUTE v_def;

  -- update_romaneio_dados: fazenda de destino dentro da transação
  v_def := pg_get_functiondef('public.update_romaneio_dados(uuid,uuid,jsonb)'::regprocedure);
  IF md5(v_def) <> '3572b5ab715cfa4539cdb3f1c08a1c08' THEN
    RAISE EXCEPTION 'update_romaneio_dados mudou desde o ensaio do ROM-14: refazer a partir da definição viva';
  END IF;
  IF (length(v_def) - length(replace(v_def, '    v_serie       TEXT;
BEGIN', ''))) / length('    v_serie       TEXT;
BEGIN') <> 1
     OR (length(v_def) - length(replace(v_def, '    IF v_row.status = ''Pendente'' THEN
        v_comprador', ''))) / length('    IF v_row.status = ''Pendente'' THEN
        v_comprador') <> 1
     OR (length(v_def) - length(replace(v_def, 'tipo_destino   = v_tipo,', ''))) / length('tipo_destino   = v_tipo,') <> 1
     OR (length(v_def) - length(replace(v_def, 'tipo_destino = v_tipo,', ''))) / length('tipo_destino = v_tipo,') <> 1 THEN
    RAISE EXCEPTION 'trechos a trocar não são únicos em update_romaneio_dados';
  END IF;
  v_def := replace(v_def, '    v_serie       TEXT;
BEGIN', '    v_serie       TEXT;
    v_fd          UUID;
BEGIN');
  v_def := replace(v_def, '    IF v_row.status = ''Pendente'' THEN
        v_comprador', '    -- ROM-14: a fazenda de destino da transferência é gravada aqui, não por UPDATE direto.
    v_fd := v_row.fazenda_destino_id;
    IF v_tipo = ''TRANSFERENCIA'' AND p_dados ? ''fazenda_destino_id'' THEN
        v_fd := nullif(p_dados->>''fazenda_destino_id'', '''')::uuid;
        IF v_fd IS NOT NULL THEN
            IF v_fd = v_row.fazenda_id THEN
                RAISE EXCEPTION ''A fazenda de destino é a mesma de origem.'';
            END IF;
            IF NOT EXISTS (SELECT 1 FROM fazendas f WHERE f.id = v_fd AND f.tenant_id = v_auth_tenant) THEN
                RAISE EXCEPTION ''Fazenda de destino inválida para este cliente.'';
            END IF;
        END IF;
    END IF;

    IF v_row.status = ''Pendente'' THEN
        v_comprador');
  v_def := replace(v_def, 'tipo_destino   = v_tipo,', 'tipo_destino   = v_tipo,
            fazenda_destino_id = v_fd,');
  v_def := replace(v_def, 'tipo_destino = v_tipo,', 'tipo_destino = v_tipo,
            fazenda_destino_id = v_fd,');
  EXECUTE v_def;
END
$m$;

REVOKE ALL ON FUNCTION public.process_romaneio_embarque(jsonb, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.process_romaneio_embarque(jsonb, uuid, uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.update_romaneio_dados(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_romaneio_dados(uuid, uuid, jsonb) TO authenticated;

CREATE OR REPLACE FUNCTION public.fn_romaneios_protege() RETURNS trigger
LANGUAGE plpgsql AS $t$
BEGIN
  -- Só as RPCs (SECURITY DEFINER: current_user = dono) mudam estas colunas; pela API (papel authenticated/anon) não.
  IF current_user IN ('authenticated', 'anon') AND (
       NEW.status IS DISTINCT FROM OLD.status OR NEW.tipo_destino IS DISTINCT FROM OLD.tipo_destino
    OR NEW.fazenda_destino_id IS DISTINCT FROM OLD.fazenda_destino_id OR NEW.animais_qtd IS DISTINCT FROM OLD.animais_qtd
    OR NEW.valor_estimado IS DISTINCT FROM OLD.valor_estimado OR NEW.valor_bruto IS DISTINCT FROM OLD.valor_bruto
    OR NEW.valor_liquido IS DISTINCT FROM OLD.valor_liquido OR NEW.acerto_data IS DISTINCT FROM OLD.acerto_data
    OR NEW.peso_chegada_kg IS DISTINCT FROM OLD.peso_chegada_kg OR NEW.mortos_qtd IS DISTINCT FROM OLD.mortos_qtd
    OR NEW.forma_preco IS DISTINCT FROM OLD.forma_preco OR NEW.preco_negociado IS DISTINCT FROM OLD.preco_negociado) THEN
    RAISE EXCEPTION 'Estes dados do romaneio só mudam pelas ações da tela (embarcar, concluir, acertar, cancelar, editar).'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END
$t$;

DROP TRIGGER IF EXISTS trg_romaneios_protege ON public.romaneios;
CREATE TRIGGER trg_romaneios_protege BEFORE UPDATE ON public.romaneios
  FOR EACH ROW EXECUTE FUNCTION public.fn_romaneios_protege();

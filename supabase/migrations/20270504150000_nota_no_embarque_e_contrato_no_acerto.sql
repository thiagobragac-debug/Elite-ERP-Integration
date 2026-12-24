-- Lote 14 (ROM-05 e VEN-02): a nota do gado sai no embarque, pelo valor estimado, e o acerto gera o complemento;
-- o acerto do romaneio sabe qual contrato a termo está sendo cumprido e a que preço.
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.registrar_acerto_romaneio(uuid,uuid,jsonb)', '0898289831ebc1033d4e4ea788b34886'),
    ('public.registrar_nota_saida(jsonb,jsonb,jsonb)', '43aefe434cad556fbdc8a4934456770a'),
    ('public.registrar_nota_saida_idem(text,jsonb,jsonb,jsonb)', 'd0c9009905e753ed9ca983bba6b4f4ca'),
    ('public.trg_nota_herda_contrato_do_pedido()', '6bd5aa6fcf04235006fe1048b32a920d'),
    ('public.fn_contrato_recalcular_entrega(uuid)', '7c564e591b2ec0edd750a94f609f91a2'),
    ('public.contrato_situacao_entrega(uuid)', '2ffe2fbd61b6b776bfaf25a1ef9cf7bf')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

ALTER TABLE public.romaneios ADD COLUMN IF NOT EXISTS contrato_id uuid REFERENCES public.contratos(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS ix_romaneios_contrato ON public.romaneios (contrato_id) WHERE contrato_id IS NOT NULL;
ALTER TABLE public.notas_saida ADD COLUMN IF NOT EXISTS nota_complementada_id uuid REFERENCES public.notas_saida(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS ix_notas_saida_complementada ON public.notas_saida (nota_complementada_id) WHERE nota_complementada_id IS NOT NULL;

-- Diferença entre as notas ativas do romaneio e o acerto (negativa = falta complementar), gravada na primeira nota.
CREATE OR REPLACE FUNCTION public.fn_romaneio_nota_diferenca(p_romaneio uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_notas numeric; v_base numeric; v_id uuid; v_dif numeric;
BEGIN
    SELECT sum(n.valor_total), (array_agg(n.id ORDER BY n.nota_complementada_id NULLS FIRST, n.created_at))[1] INTO v_notas, v_id
      FROM public.notas_saida n WHERE n.romaneio_id = p_romaneio AND n.status IS DISTINCT FROM 'canceled';
    IF v_id IS NULL THEN RETURN NULL; END IF;
    SELECT CASE WHEN coalesce(r.valor_bruto, 0) > 0 THEN coalesce(r.valor_bruto, 0) + coalesce(r.valor_bonificacoes, 0) ELSE coalesce(r.valor_estimado, 0) END
      INTO v_base FROM public.romaneios r WHERE r.id = p_romaneio;
    IF coalesce(v_base, 0) <= 0 THEN RETURN NULL; END IF;
    v_dif := round(v_notas - v_base, 2);
    IF abs(v_dif) <= 0.05 THEN v_dif := 0; END IF;
    UPDATE public.notas_saida SET divergencia_acerto = nullif(v_dif, 0) WHERE id = v_id AND divergencia_acerto IS DISTINCT FROM nullif(v_dif, 0);
    RETURN v_dif;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_romaneio_nota_diferenca(uuid) FROM PUBLIC, anon, authenticated;

-- O título do gado nasce na chegada ou no acerto: se a nota saiu antes, no embarque, ele já nasce ligado a ela.
CREATE OR REPLACE FUNCTION public.trg_titulo_romaneio_acha_nota()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    SELECT n.id INTO NEW.nota_saida_id FROM public.notas_saida n
     WHERE n.romaneio_id = NEW.romaneio_id AND n.tenant_id = NEW.tenant_id AND n.status IS DISTINCT FROM 'canceled'
     ORDER BY n.nota_complementada_id NULLS FIRST, n.created_at LIMIT 1;
    RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.trg_titulo_romaneio_acha_nota() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_a_titulo_romaneio_acha_nota ON public.contas_receber;
CREATE TRIGGER trg_a_titulo_romaneio_acha_nota BEFORE INSERT ON public.contas_receber
    FOR EACH ROW WHEN (NEW.romaneio_id IS NOT NULL AND NEW.nota_saida_id IS NULL) EXECUTE FUNCTION public.trg_titulo_romaneio_acha_nota();

-- Contratos de venda de gado do comprador, com o preço combinado (fixo) ou a média das fixações.
CREATE OR REPLACE FUNCTION public.contratos_para_acerto(p_romaneio uuid)
 RETURNS TABLE(id uuid, numero text, unidade text, preco numeric, quantidade numeric, entregue numeric, fixado numeric, falta_fixar boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    r record;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar o acerto de romaneios.' USING ERRCODE = '42501';
    END IF;
    SELECT x.comprador, x.comprador_cnpj, x.contrato_id, x.fazenda_id INTO r FROM public.romaneios x WHERE x.id = p_romaneio AND x.tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Romaneio não encontrado.'; END IF;
    PERFORM auth_helpers.exige_fazenda(r.fazenda_id);
    RETURN QUERY
    SELECT k.id, k.numero_contrato, CASE WHEN lower(btrim(k.unidade)) IN ('@', 'arroba') THEN '@' ELSE lower(btrim(k.unidade)) END,
           round(CASE WHEN f.qtd > 0 THEN f.valor / f.qtd ELSE nullif(k.preco_unitario, 0) END, 4),
           k.quantidade, coalesce(k.volume_entregue, 0), coalesce(f.qtd, 0),
           k.mecanismo_preco IN ('to_fix', 'exchange') AND coalesce(f.qtd, 0) = 0
      FROM public.contratos k
      JOIN public.parceiros pa ON pa.id = k.cliente_id
      LEFT JOIN LATERAL (SELECT sum(x.quantidade) AS qtd, sum(x.quantidade * x.preco_unitario) AS valor
                           FROM public.contratos_fixacoes x WHERE x.contrato_id = k.id) f ON true
     WHERE k.tenant_id = v_tenant
       AND ((k.aprovacao = 'APROVADO' AND k.status = 'active') OR k.id = r.contrato_id)
       AND lower(btrim(coalesce(k.unidade, ''))) IN ('@', 'arroba', 'kg', 'cab')
       AND ((nullif(regexp_replace(coalesce(r.comprador_cnpj, ''), '\D', '', 'g'), '') IS NOT NULL
             AND regexp_replace(coalesce(pa.cnpj_cpf, ''), '\D', '', 'g') = regexp_replace(r.comprador_cnpj, '\D', '', 'g'))
            OR lower(btrim(pa.nome)) = lower(btrim(coalesce(r.comprador, ''))) OR k.id = r.contrato_id)
     ORDER BY (k.id = r.contrato_id) DESC NULLS LAST, k.entrega_fim NULLS LAST, k.created_at;
END;
$function$;
REVOKE ALL ON FUNCTION public.contratos_para_acerto(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.contratos_para_acerto(uuid) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.trg_nota_herda_contrato_do_pedido()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.contrato_id IS NULL AND NEW.pedido_id IS NOT NULL THEN
        SELECT contrato_id INTO NEW.contrato_id FROM public.pedidos_venda WHERE id = NEW.pedido_id;
    END IF;
    IF NEW.contrato_id IS NULL AND NEW.romaneio_id IS NOT NULL THEN
        SELECT contrato_id INTO NEW.contrato_id FROM public.romaneios WHERE id = NEW.romaneio_id;
    END IF;
    RETURN NEW;
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_contrato_recalcular_entrega(p_contrato_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v     numeric;
    ct    public.contratos%ROWTYPE;
    v_min numeric;
    v_fix numeric;
    v_ok  boolean;
BEGIN
    IF p_contrato_id IS NULL THEN
        RETURN;
    END IF;
    -- Romaneio acertado neste contrato conta uma vez, pelo peso do acerto (a nota do embarque sai em cabeças e o
    -- complemento é só de valor); as demais notas contam pelos itens.
    SELECT COALESCE(round(SUM(public.fn_contrato_converte(i.quantidade, i.unidade, i.base_peso, k.unidade)), 3), 0)
           + COALESCE((SELECT round(SUM(public.fn_contrato_converte(h.quantidade, h.unidade, h.base_peso, k2.unidade)), 3)
                         FROM public.romaneios r2 JOIN public.contratos k2 ON k2.id = r2.contrato_id
                        CROSS JOIN LATERAL public.fn_romaneio_item_nota(r2.id, r2.valor_bruto) h
                        WHERE r2.contrato_id = p_contrato_id AND r2.acerto_data IS NOT NULL
                          AND EXISTS (SELECT 1 FROM public.notas_saida n2 WHERE n2.romaneio_id = r2.id AND n2.contrato_id = p_contrato_id AND n2.status IS DISTINCT FROM 'canceled')), 0)
      INTO v
      FROM public.contratos k
      LEFT JOIN public.notas_saida n ON n.contrato_id = k.id AND n.status IS DISTINCT FROM 'canceled'
           AND NOT EXISTS (SELECT 1 FROM public.romaneios r1 WHERE r1.id = n.romaneio_id AND r1.contrato_id = k.id AND r1.acerto_data IS NOT NULL)
      LEFT JOIN public.notas_saida_itens i ON i.nota_id = n.id
     WHERE k.id = p_contrato_id;
    UPDATE public.contratos SET volume_entregue = COALESCE(v, 0)
     WHERE id = p_contrato_id AND volume_entregue IS DISTINCT FROM COALESCE(v, 0);

    SELECT * INTO ct FROM public.contratos WHERE id = p_contrato_id;
    IF NOT FOUND OR ct.quantidade IS NULL OR ct.quantidade <= 0 OR ct.aprovacao IS DISTINCT FROM 'APROVADO' THEN
        RETURN;
    END IF;

    v_min := round(ct.quantidade * (1 - COALESCE(ct.tolerancia_pct, 0) / 100), 3);
    v_ok := ct.volume_entregue > 0 AND ct.volume_entregue >= v_min;
    IF v_ok AND ct.mecanismo_preco IN ('to_fix', 'exchange') THEN
        SELECT COALESCE(SUM(quantidade), 0) INTO v_fix FROM public.contratos_fixacoes WHERE contrato_id = ct.id;
        v_ok := v_fix >= ct.volume_entregue - 0.001;
    END IF;

    PERFORM set_config('app.contrato_encerramento', 'on', true);
    IF ct.status = 'active' AND v_ok THEN
        UPDATE public.contratos
           SET status = 'completed', encerramento_motivo = 'ENTREGA', encerrado_em = now(), encerrado_por = NULL, encerramento_obs = NULL
         WHERE id = ct.id;
    ELSIF ct.status = 'completed' AND ct.encerramento_motivo = 'ENTREGA' AND NOT v_ok THEN
        UPDATE public.contratos
           SET status = 'active', encerramento_motivo = NULL, encerrado_em = NULL, encerrado_por = NULL, encerramento_obs = NULL
         WHERE id = ct.id;
    END IF;
    PERFORM set_config('app.contrato_encerramento', '', true);
END
$function$;

CREATE OR REPLACE FUNCTION public.contrato_situacao_entrega(p_contrato_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  k record;
  v_contratado numeric;
  v_entregue numeric;
  v_tol numeric;
  v_minimo numeric;
  v_saldo numeric;
  v_dentro boolean;
  v_janela_fim date;
  v_vencida boolean;
  v_falta numeric;
  v_multa numeric;
  v_fora jsonb;
BEGIN
  SELECT * INTO k FROM public.contratos WHERE id = p_contrato_id;
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  v_contratado := coalesce(k.quantidade, 0);
  v_entregue := coalesce(k.volume_entregue, 0);
  v_tol := greatest(0, coalesce(k.tolerancia_pct, 0));
  v_minimo := round(v_contratado * (1 - v_tol / 100), 3);
  v_saldo := greatest(0, v_contratado - v_entregue);
  v_dentro := v_contratado > 0
    AND abs(v_contratado - v_entregue) <= v_contratado * v_tol / 100 + 0.000000001;
  v_janela_fim := coalesce(k.entrega_fim, k.data_fim);
  v_vencida := v_janela_fim IS NOT NULL AND public.fn_hoje_tenant() > v_janela_fim
    AND v_saldo > 0 AND NOT v_dentro;
  v_falta := greatest(0, v_minimo - v_entregue);
  v_multa := CASE
    WHEN v_vencida AND v_falta > 0 AND coalesce(k.multa_pct, 0) > 0 AND coalesce(k.preco_unitario, 0) > 0
    THEN round(v_falta * k.preco_unitario * k.multa_pct / 100, 2)
    ELSE NULL
  END;

  SELECT jsonb_agg(jsonb_build_object('unidade', x.unidade, 'base_peso', x.base_peso, 'quantidade', x.qtd)) INTO v_fora
    FROM (SELECT i.unidade, i.base_peso, sum(i.quantidade) AS qtd
            FROM public.notas_saida n JOIN public.notas_saida_itens i ON i.nota_id = n.id
           WHERE n.contrato_id = p_contrato_id AND n.status IS DISTINCT FROM 'canceled'
             AND coalesce(i.quantidade, 0) > 0
             AND NOT EXISTS (SELECT 1 FROM public.romaneios r1 WHERE r1.id = n.romaneio_id AND r1.contrato_id = p_contrato_id AND r1.acerto_data IS NOT NULL)
             AND public.fn_contrato_converte(i.quantidade, i.unidade, i.base_peso, k.unidade) IS NULL
           GROUP BY 1, 2) x;

  RETURN jsonb_build_object(
    'nao_convertidos', coalesce(v_fora, '[]'::jsonb),
    'contratado', v_contratado,
    'entregue', v_entregue,
    'saldo', v_saldo,
    'minimo', v_minimo,
    'maximo', round(v_contratado * (1 + v_tol / 100), 3),
    'dentro_da_faixa', v_dentro,
    'janela_vencida', v_vencida,
    'falta_fora_da_faixa', v_falta,
    'multa_estimada', v_multa
  );
END
$function$;

CREATE OR REPLACE FUNCTION public.registrar_acerto_romaneio(p_id uuid, p_tenant_id uuid, p_acerto jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant   uuid;
    v_hoje          date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_rom           record;
    v_status_final  text;
    v_vivos         integer;
    v_peso_emb      numeric;
    v_todos_peso    boolean;
    v_base          text;
    v_data          date;
    v_venc          date;
    v_preco         numeric;
    v_carcaca       numeric;
    v_peso_vivo     numeric;
    v_bruto         numeric;
    v_bonus         numeric;
    v_desc          numeric;
    v_funrural      numeric;
    v_funrural_pct  numeric;
    v_liquido       numeric;
    v_rend          numeric;
    v_arrobas       numeric;
    v_obs           text;
    v_titulo        record;
    v_cliente       uuid;
    v_categoria     uuid;
    v_descricao     text;
    v_dif           numeric;
    v_ajuste        uuid;
    v_titulo_novo   boolean := false;
    -- PCT-18 (ROM-04 / VIVO-09)
    v_ajustes       jsonb;
    v_g_bonus       numeric;
    v_g_desc        numeric;
    v_own_bonus     numeric := 0;
    v_own_desc      numeric := 0;
    v_calc          jsonb := '[]'::jsonb;
    v_cat           record;
    v_n_cat         int;
    v_cab_inf       int;
    v_motivo_div    text;
    v_funrural_base numeric;
    v_base_cfg      text;
    v_base_esperada numeric;
    v_n_ani         int;
    r               record;
    v_contrato      uuid;
    v_dif_nota      numeric;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzr.fazenda_id FROM public.romaneios zzr WHERE zzr.id = p_id));

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar o acerto de romaneios.';
    END IF;

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_acerto IS NULL OR jsonb_typeof(p_acerto) <> 'object' THEN
        RAISE EXCEPTION 'Informe os dados do acerto.';
    END IF;

    SELECT * INTO v_rom
      FROM romaneios
     WHERE id = p_id AND tenant_id = v_auth_tenant
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado.';
    END IF;
    IF v_rom.status IS DISTINCT FROM 'Concluído' THEN
        RAISE EXCEPTION 'O acerto só pode ser lançado depois da chegada (romaneio Concluído). Status atual: %.', coalesce(v_rom.status, '—');
    END IF;
    IF v_rom.tipo_destino IS NULL OR v_rom.tipo_destino NOT IN ('ABATE', 'VENDA') THEN
        RAISE EXCEPTION 'Só romaneios de abate ou venda têm acerto (transferência entre fazendas não gera receita).';
    END IF;
    v_status_final := CASE v_rom.tipo_destino WHEN 'VENDA' THEN 'VENDIDO' ELSE 'ABATIDO' END;

    -- Animais que chegaram vivos (os mortos no transporte ficaram como MORTO) e o peso de embarque.
    SELECT count(*), coalesce(sum(coalesce(ra.peso_embarque, 0)), 0), coalesce(bool_and(coalesce(ra.peso_embarque, 0) > 0), false)
      INTO v_vivos, v_peso_emb, v_todos_peso
      FROM animais a
      LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final;
    IF v_vivos = 0 THEN
        RAISE EXCEPTION 'Este romaneio não tem animais % para acertar.', lower(v_status_final);
    END IF;

    -- ── Dados informados ─────────────────────────────────────────────────────
    v_base := upper(btrim(coalesce(p_acerto->>'base', '')));
    IF v_base NOT IN ('CARCACA', 'PESO_VIVO', 'CABECA', 'VALOR', 'CATEGORIA', 'ANIMAL') THEN
        RAISE EXCEPTION 'Forma de apuração inválida. Use carcaça do lote, por categoria, por animal, peso vivo, por cabeça ou valor fechado.';
    END IF;

    v_data := coalesce(nullif(p_acerto->>'data_acerto', '')::date, v_hoje);
    IF v_data > v_hoje THEN
        RAISE EXCEPTION 'A data do acerto não pode ser futura.';
    END IF;
    IF v_rom.data_chegada IS NOT NULL AND v_data < v_rom.data_chegada THEN
        RAISE EXCEPTION 'A data do acerto não pode ser anterior à chegada (%).', to_char(v_rom.data_chegada, 'DD/MM/YYYY');
    END IF;

    v_venc := nullif(p_acerto->>'data_vencimento', '')::date;
    IF v_venc IS NOT NULL AND v_rom.data IS NOT NULL AND v_venc < v_rom.data THEN
        RAISE EXCEPTION 'O vencimento não pode ser anterior ao embarque (%).', to_char(v_rom.data, 'DD/MM/YYYY');
    END IF;

    v_preco        := nullif(p_acerto->>'preco', '')::numeric;
    v_carcaca      := nullif(p_acerto->>'peso_carcaca_kg', '')::numeric;
    v_peso_vivo    := nullif(p_acerto->>'peso_vivo_kg', '')::numeric;
    v_bonus        := coalesce(nullif(p_acerto->>'bonificacoes', '')::numeric, 0);
    v_desc         := coalesce(nullif(p_acerto->>'descontos', '')::numeric, 0);
    v_funrural     := coalesce(nullif(p_acerto->>'funrural', '')::numeric, 0);
    v_funrural_pct := nullif(p_acerto->>'funrural_pct', '')::numeric;
    v_obs          := nullif(btrim(coalesce(p_acerto->>'observacao', '')), '');

    IF v_bonus < 0 OR v_desc < 0 OR v_funrural < 0 THEN
        RAISE EXCEPTION 'Bonificações, descontos e Funrural não podem ser negativos.';
    END IF;
    IF v_funrural_pct IS NOT NULL AND (v_funrural_pct < 0 OR v_funrural_pct > 10) THEN
        RAISE EXCEPTION 'Percentual de Funrural/Senar inválido (0 a 10%%).';
    END IF;
    IF v_obs IS NOT NULL AND char_length(v_obs) > 500 THEN
        RAISE EXCEPTION 'A observação do acerto deve ter no máximo 500 caracteres.';
    END IF;
    -- PCT-18 (ROM-04): bonificações e descontos em linhas nomeadas; quando vierem, a soma delas vale no lugar dos totais.
    v_ajustes := p_acerto->'ajustes';
    IF v_ajustes IS NOT NULL AND jsonb_typeof(v_ajustes) = 'array' AND jsonb_array_length(v_ajustes) > 0 THEN
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(v_ajustes) AS j(tipo text, descricao text, valor numeric)
                    WHERE upper(coalesce(j.tipo, '')) NOT IN ('BONIFICACAO', 'DESCONTO')
                       OR coalesce(j.valor, 0) <= 0 OR nullif(btrim(coalesce(j.descricao, '')), '') IS NULL) THEN
            RAISE EXCEPTION 'Cada bonificação ou desconto precisa de descrição e valor maior que zero.';
        END IF;
        SELECT coalesce(sum(j.valor) FILTER (WHERE upper(j.tipo) = 'BONIFICACAO'), 0),
               coalesce(sum(j.valor) FILTER (WHERE upper(j.tipo) = 'DESCONTO'), 0)
          INTO v_bonus, v_desc
          FROM jsonb_to_recordset(v_ajustes) AS j(tipo text, descricao text, valor numeric);
    ELSE
        v_ajustes := NULL;
    END IF;
    v_g_bonus := v_bonus;
    v_g_desc  := v_desc;
    v_funrural_base := nullif(p_acerto->>'funrural_base', '')::numeric;
    v_cab_inf := nullif(p_acerto->>'cabecas_abatidas', '')::int;
    v_motivo_div := nullif(btrim(coalesce(p_acerto->>'divergencia_motivo', '')), '');


    -- VEN-02: contrato a termo que este embarque cumpre (o preço fixado é sugerido na tela; a nota herda o contrato).
    v_contrato := CASE WHEN p_acerto ? 'contrato_id' THEN nullif(p_acerto->>'contrato_id', '')::uuid ELSE v_rom.contrato_id END;
    IF v_contrato IS NOT NULL AND v_contrato IS DISTINCT FROM v_rom.contrato_id
       AND NOT EXISTS (SELECT 1 FROM public.contratos k WHERE k.id = v_contrato AND k.tenant_id = v_auth_tenant
                          AND k.cliente_id IS NOT NULL AND k.aprovacao = 'APROVADO' AND k.status = 'active') THEN
        RAISE EXCEPTION 'O contrato escolhido não está ativo e aprovado para venda.' USING ERRCODE = 'P0001';
    END IF;

    -- ── Valor bruto conforme a forma de apuração ─────────────────────────────
    IF v_base = 'CARCACA' THEN
        IF coalesce(v_carcaca, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o peso de carcaça total do lote (kg).';
        END IF;
        IF coalesce(v_preco, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o preço da arroba no acerto.';
        END IF;
        v_arrobas := v_carcaca / 15;
        v_bruto   := round(v_arrobas * v_preco, 2);
        IF v_peso_emb > 0 AND v_todos_peso THEN
            v_rend := round(v_carcaca / v_peso_emb * 100, 2);
            IF v_rend < 35 OR v_rend > 70 THEN
                RAISE EXCEPTION 'Rendimento de % %% fora do plausível (35 a 70%%): peso de carcaça % kg para % kg embarcados. Informe o peso de carcaça TOTAL do lote, em kg.',
                    replace(v_rend::text, '.', ','), round(v_carcaca), round(v_peso_emb);
            END IF;
        END IF;
        v_peso_vivo := NULL;
    ELSIF v_base = 'PESO_VIVO' THEN
        IF coalesce(v_peso_vivo, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o peso vivo total de balança (kg).';
        END IF;
        IF coalesce(v_preco, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o preço por kg vivo.';
        END IF;
        IF v_peso_vivo > 1500 * v_vivos THEN
            RAISE EXCEPTION 'Peso vivo de % kg é incompatível com % animal(is).', round(v_peso_vivo), v_vivos;
        END IF;
        v_arrobas := v_peso_vivo / 30;
        v_bruto   := round(v_peso_vivo * v_preco, 2);
        v_carcaca := NULL;
    ELSIF v_base = 'CABECA' THEN
        IF coalesce(v_preco, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o preço por cabeça.';
        END IF;
        v_bruto     := round(v_preco * v_vivos, 2);
        v_carcaca   := NULL;
        v_peso_vivo := NULL;
    ELSIF v_base = 'CATEGORIA' THEN
        IF p_acerto->'categorias' IS NULL OR jsonb_typeof(p_acerto->'categorias') <> 'array'
           OR jsonb_array_length(p_acerto->'categorias') = 0 THEN
            RAISE EXCEPTION 'Informe ao menos uma categoria no acerto (cabeças, kg de carcaça e preço da arroba).';
        END IF;
        v_bruto := 0; v_carcaca := 0; v_n_cat := 0; v_cab_inf := 0;
        FOR v_cat IN SELECT btrim(c.categoria) AS categoria, c.cabecas, c.peso_carcaca_kg, c.preco_arroba
                       FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text, cabecas int, peso_carcaca_kg numeric, preco_arroba numeric)
        LOOP
            IF coalesce(v_cat.categoria, '') = '' OR coalesce(v_cat.cabecas, 0) <= 0
               OR coalesce(v_cat.peso_carcaca_kg, 0) <= 0 OR coalesce(v_cat.preco_arroba, 0) <= 0 THEN
                RAISE EXCEPTION 'Cada categoria precisa de nome, cabeças, kg de carcaça e preço da arroba maiores que zero.';
            END IF;
            v_bruto   := v_bruto + round(v_cat.peso_carcaca_kg / 15 * v_cat.preco_arroba, 2);
            v_carcaca := v_carcaca + v_cat.peso_carcaca_kg;
            v_cab_inf := v_cab_inf + v_cat.cabecas;
            v_n_cat   := v_n_cat + 1;
        END LOOP;
        IF (SELECT count(DISTINCT lower(btrim(c.categoria))) FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text)) <> v_n_cat THEN
            RAISE EXCEPTION 'Há categoria repetida no acerto.';
        END IF;
        -- toda categoria do acerto existe entre os animais do romaneio e vice-versa
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text)
                    WHERE NOT EXISTS (SELECT 1 FROM animais a WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant
                                         AND a.status = v_status_final
                                         AND lower(btrim(coalesce(a.categoria, 'Sem categoria'))) = lower(btrim(c.categoria)))) THEN
            RAISE EXCEPTION 'Há categoria no acerto que não existe entre os animais deste romaneio.';
        END IF;
        IF EXISTS (SELECT 1 FROM animais a
                    WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
                      AND NOT EXISTS (SELECT 1 FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text)
                                       WHERE lower(btrim(c.categoria)) = lower(btrim(coalesce(a.categoria, 'Sem categoria'))))) THEN
            RAISE EXCEPTION 'Há animal de categoria que ficou fora do acerto. Inclua todas as categorias do romaneio.';
        END IF;
        v_arrobas := v_carcaca / 15;
        v_preco   := round(v_bruto / v_arrobas, 2);   -- preço médio da arroba
        IF v_peso_emb > 0 AND v_todos_peso THEN
            v_rend := round(v_carcaca / v_peso_emb * 100, 2);
            IF v_rend < 35 OR v_rend > 70 THEN
                RAISE EXCEPTION 'RENDIMENTO_PLAUSIVEL: rendimento de % %% fora do plausível (35 a 70%%): % kg de carcaça para % kg embarcados.',
                    replace(v_rend::text, '.', ','), round(v_carcaca), round(v_peso_emb);
            END IF;
        END IF;
        v_peso_vivo := NULL;
        -- valor de cada animal = parte do valor da sua categoria, pelo peso de embarque
        SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'bruto', x.bruto, 'preco', x.preco)), '[]'::jsonb) INTO v_calc
          FROM (
            SELECT an.id, cats.preco,
                   round(cats.valor * CASE WHEN tot.sp > 0 THEN an.peso / tot.sp ELSE 1.0 / tot.n END, 2) AS bruto
              FROM (SELECT a.id, lower(btrim(coalesce(a.categoria, 'Sem categoria'))) AS cat, coalesce(ra.peso_embarque, 0) AS peso
                      FROM animais a LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
                     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final) an
              JOIN (SELECT lower(btrim(c.categoria)) AS cat, c.preco_arroba AS preco,
                           round(c.peso_carcaca_kg / 15 * c.preco_arroba, 2) AS valor
                      FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text, peso_carcaca_kg numeric, preco_arroba numeric)) cats
                ON cats.cat = an.cat
              JOIN (SELECT lower(btrim(coalesce(a.categoria, 'Sem categoria'))) AS cat, count(*) AS n, sum(coalesce(ra.peso_embarque, 0)) AS sp
                      FROM animais a LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
                     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
                     GROUP BY 1) tot
                ON tot.cat = an.cat
          ) x;
    ELSIF v_base = 'ANIMAL' THEN
        IF p_acerto->'animais' IS NULL OR jsonb_typeof(p_acerto->'animais') <> 'array' THEN
            RAISE EXCEPTION 'Informe o peso de carcaça de cada animal.';
        END IF;
        SELECT count(*), count(DISTINCT j.animal_id) INTO v_n_ani, v_n_cat
          FROM jsonb_to_recordset(p_acerto->'animais') AS j(animal_id uuid);
        IF v_n_ani <> v_n_cat THEN
            RAISE EXCEPTION 'Há animal repetido na lista do acerto.';
        END IF;
        IF v_n_ani <> v_vivos THEN
            RAISE EXCEPTION 'A lista do acerto tem % animal(is), mas o romaneio tem % para acertar. Informe todos.', v_n_ani, v_vivos;
        END IF;
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_acerto->'animais') AS j(animal_id uuid)
                    WHERE NOT EXISTS (SELECT 1 FROM animais a WHERE a.id = j.animal_id AND a.romaneio_id = p_id
                                         AND a.tenant_id = v_auth_tenant AND a.status = v_status_final)) THEN
            RAISE EXCEPTION 'Há animal na lista do acerto que não pertence a este romaneio.';
        END IF;
        v_bruto := 0; v_carcaca := 0; v_own_bonus := 0; v_own_desc := 0;
        FOR r IN SELECT j.animal_id, j.peso_carcaca_kg AS kg, j.preco_arroba AS preco, coalesce(j.bonificacao, 0) AS bon,
                        coalesce(j.desconto, 0) AS des, coalesce(ra.peso_embarque, 0) AS pe, a.brinco,
                        jsonb_strip_nulls(jsonb_build_object('acabamento', nullif(btrim(coalesce(j.acabamento, '')), ''),
                                'denticao', nullif(btrim(coalesce(j.denticao, '')), ''),
                                'conformacao', nullif(btrim(coalesce(j.conformacao, '')), ''),
                                'observacao', nullif(btrim(coalesce(j.observacao, '')), ''),
                                'condenado_kg', nullif(greatest(j.condenado_kg, 0), 0),
                                'condenado_motivo', nullif(btrim(coalesce(j.condenado_motivo, '')), ''))) AS classif
                   FROM jsonb_to_recordset(p_acerto->'animais') AS j(animal_id uuid, peso_carcaca_kg numeric, preco_arroba numeric,
                            acabamento text, denticao text, conformacao text, observacao text, bonificacao numeric, desconto numeric,
                            condenado_kg numeric, condenado_motivo text)
                   JOIN animais a ON a.id = j.animal_id
                   LEFT JOIN romaneios_animais ra ON ra.animal_id = j.animal_id AND ra.romaneio_id = p_id
        LOOP
            IF coalesce(r.kg, 0) <= 0 OR coalesce(r.preco, 0) <= 0 OR r.bon < 0 OR r.des < 0 THEN
                RAISE EXCEPTION 'O animal % precisa de peso de carcaça e preço da arroba maiores que zero (bonificação e desconto não podem ser negativos).', r.brinco;
            END IF;
            IF r.pe > 0 AND (r.kg / r.pe * 100 < 35 OR r.kg / r.pe * 100 > 70) THEN
                RAISE EXCEPTION 'RENDIMENTO_PLAUSIVEL: animal %: % kg de carcaça para % kg embarcados dá % %% (aceito de 35 a 70%%).',
                    r.brinco, r.kg, r.pe, replace(round(r.kg / r.pe * 100, 1)::text, '.', ',');
            END IF;
            v_bruto     := v_bruto + round(r.kg / 15 * r.preco, 2);
            v_carcaca   := v_carcaca + r.kg;
            v_own_bonus := v_own_bonus + r.bon;
            v_own_desc  := v_own_desc + r.des;
            v_calc := v_calc || jsonb_build_object('id', r.animal_id, 'bruto', round(r.kg / 15 * r.preco, 2), 'preco', r.preco,
                        'kg', r.kg, 'bon', r.bon, 'des', r.des,
                        'rend', CASE WHEN r.pe > 0 THEN round(r.kg / r.pe * 100, 2) END, 'classif', r.classif);
        END LOOP;
        IF nullif(p_acerto->>'peso_carcaca_kg', '') IS NOT NULL
           AND abs((p_acerto->>'peso_carcaca_kg')::numeric - v_carcaca) > 0.5 THEN
            RAISE EXCEPTION 'CARCACA_SOMA: a soma dos animais (% kg) não bate com o peso de carcaça total informado (% kg).',
                v_carcaca, (p_acerto->>'peso_carcaca_kg')::numeric;
        END IF;
        v_arrobas := v_carcaca / 15;
        v_preco   := round(v_bruto / v_arrobas, 2);
        v_bonus   := v_bonus + v_own_bonus;
        v_desc    := v_desc + v_own_desc;
        v_cab_inf := v_n_ani;
        IF v_peso_emb > 0 AND v_todos_peso THEN
            v_rend := round(v_carcaca / v_peso_emb * 100, 2);
        END IF;
        v_peso_vivo := NULL;
    ELSE
        v_bruto := nullif(p_acerto->>'valor_bruto', '')::numeric;
        IF coalesce(v_bruto, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o valor bruto do acerto.';
        END IF;
        v_bruto     := round(v_bruto, 2);
        v_preco     := NULL;
        v_carcaca   := NULL;
        v_peso_vivo := NULL;
    END IF;

    v_bonus    := round(v_bonus, 2);
    v_desc     := round(v_desc, 2);
    v_funrural := round(v_funrural, 2);
    v_liquido  := v_bruto + v_bonus - v_desc - v_funrural;
    IF v_liquido <= 0 THEN
        RAISE EXCEPTION 'O valor líquido do acerto precisa ser maior que zero (bruto % + bonificações % - descontos % - Funrural %).',
            v_bruto, v_bonus, v_desc, v_funrural;
    END IF;

    -- PCT-18 (ROM-04): divergência entre cabeças que chegaram e cabeças abatidas/informadas pelo frigorífico
    IF v_cab_inf IS NOT NULL AND v_cab_inf <> v_vivos THEN
        IF v_motivo_div IS NULL OR char_length(v_motivo_div) < 5 THEN
            RAISE EXCEPTION 'DIVERGENCIA_CABECAS: o frigorífico informou % cabeça(s), mas % chegaram vivas. Explique a diferença (mínimo 5 letras).',
                v_cab_inf, v_vivos;
        END IF;
    ELSE
        v_motivo_div := NULL;
    END IF;

    -- PCT-18 (VIVO-09): base do Funrural/Senar explícita e conforme a Configuração fiscal
    IF v_funrural_base IS NOT NULL THEN
        SELECT c.funrural_venda_base INTO v_base_cfg FROM public.tenant_config_fiscal c WHERE c.tenant_id = v_auth_tenant;
        v_base_cfg := coalesce(v_base_cfg, 'BRUTO_BONIF');
        v_base_esperada := v_bruto
            + CASE WHEN v_base_cfg IN ('BRUTO_BONIF', 'BRUTO_BONIF_DESC') THEN v_bonus ELSE 0 END
            - CASE WHEN v_base_cfg = 'BRUTO_BONIF_DESC' THEN v_desc ELSE 0 END;
        IF abs(v_funrural_base - v_base_esperada) > 0.02 THEN
            RAISE EXCEPTION 'FUNRURAL_BASE: a base do Funrural informada (R$ %) não é a da Configuração fiscal (R$ %).',
                v_funrural_base, round(v_base_esperada, 2);
        END IF;
        IF v_funrural_pct IS NOT NULL AND abs(v_funrural - round(v_funrural_base * v_funrural_pct / 100, 2)) > 0.02 THEN
            RAISE EXCEPTION 'FUNRURAL_BASE: o Funrural (R$ %) não confere com % %% sobre a base de R$ %.',
                v_funrural, v_funrural_pct, v_funrural_base;
        END IF;
    END IF;

    -- ── Conta a receber ──────────────────────────────────────────────────────
    v_descricao := 'Venda de animais - Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8))
        || ' (' || CASE v_rom.tipo_destino WHEN 'ABATE' THEN 'abate' ELSE 'venda' END
        || ') - ' || coalesce(nullif(btrim(v_rom.comprador), ''), 'comprador não informado')
        || ' - ' || v_vivos || ' cab. (acerto de ' || to_char(v_data, 'DD/MM/YYYY') || ')';

    SELECT * INTO v_titulo
      FROM contas_receber
     WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant
     ORDER BY created_at
     LIMIT 1
       FOR UPDATE;

    IF FOUND THEN
        IF upper(coalesce(v_titulo.status, '')) <> 'PENDENTE' THEN
            RAISE EXCEPTION 'A conta a receber deste romaneio já foi baixada (status %). Estorne o recebimento no Financeiro antes de lançar ou refazer o acerto.',
                coalesce(v_titulo.status, '—');
        END IF;
        -- FIN-08: refazer o acerto junta de novo as parcelas ainda abertas num só título (o parcelamento é reaplicado abaixo).
        IF EXISTS (SELECT 1 FROM contas_receber WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND id <> v_titulo.id) THEN
            IF EXISTS (SELECT 1 FROM contas_receber WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant
                          AND (upper(coalesce(status, '')) <> 'PENDENTE' OR coalesce(valor_baixado, 0) > 0 OR coalesce(valor_pago, 0) > 0)) THEN
                RAISE EXCEPTION 'Uma parcela deste acerto já foi recebida. Estorne o recebimento no Financeiro antes de refazer o acerto.';
            END IF;
            PERFORM set_config('app.origem_titulo', '1', true);
            DELETE FROM contas_receber WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND id <> v_titulo.id;
            PERFORM set_config('app.origem_titulo', '', true);
        END IF;
        UPDATE contas_receber
           SET valor_total     = v_liquido,
               data_vencimento = coalesce(v_venc, data_vencimento),
               descricao       = v_descricao
         WHERE id = v_titulo.id;
        v_venc := coalesce(v_venc, v_titulo.data_vencimento);
    ELSE
        -- Romaneio concluído sem valor estimado (ou com o título apagado): o acerto cria o título.
        SELECT pa.id INTO v_cliente
          FROM parceiros pa
         WHERE pa.tenant_id = v_auth_tenant
           AND (
                 (nullif(regexp_replace(coalesce(v_rom.comprador_cnpj, ''), '\D', '', 'g'), '') IS NOT NULL
                  AND regexp_replace(coalesce(pa.cnpj_cpf, ''), '\D', '', 'g')
                      = regexp_replace(v_rom.comprador_cnpj, '\D', '', 'g'))
              OR lower(btrim(pa.nome)) = lower(btrim(coalesce(v_rom.comprador, '')))
           )
         ORDER BY pa.is_customer DESC NULLS LAST, pa.created_at
         LIMIT 1;

        SELECT c.id INTO v_categoria
          FROM categorias_sistema c
         WHERE c.tenant_id = v_auth_tenant AND c.modulo = 'financeiro'
           AND lower(c.nome) IN ('venda de animais', 'receita operacional')
         ORDER BY (lower(c.nome) = 'venda de animais') DESC
         LIMIT 1;

        v_venc := coalesce(v_venc, v_data + 30);
        INSERT INTO contas_receber (
            tenant_id, fazenda_id, cliente_id, descricao, valor_total,
            data_vencimento, status, categoria_id, romaneio_id
        ) VALUES (
            v_auth_tenant, v_rom.fazenda_id, v_cliente, v_descricao, v_liquido,
            v_venc, 'PENDENTE', v_categoria, p_id
        );
        v_titulo_novo := true;
    END IF;

    -- PCT-15: lote, emissão, documento e parcela do título (também quando o acerto criou o título).
    PERFORM public.fn_romaneio_vincula_lote(p_id);
    -- FIN-08: entrada + N parcelas (opcional).
    PERFORM public.fn_romaneio_parcelar_titulo(p_id, v_auth_tenant, p_acerto->'parcelas', v_liquido, v_data);

    -- ── Valor de venda por animal ────────────────────────────────────────────
    -- Proporcional ao peso de embarque (animal mais pesado vale mais). Venda por cabeça, ou
    -- romaneio antigo sem peso por animal, divide igualmente.
IF v_base IN ('CATEGORIA', 'ANIMAL') THEN
        -- PCT-18 (ROM-04): cada animal vale o seu bruto (categoria ou carcaça individual) + a parte dos ajustes gerais.
        UPDATE animais a
           SET valor_venda = round(c.bruto * (v_bruto + v_g_bonus - v_g_desc - v_funrural) / v_bruto, 2)
                             + coalesce(c.bon, 0) - coalesce(c.des, 0)
          FROM jsonb_to_recordset(v_calc) AS c(id uuid, bruto numeric, bon numeric, des numeric)
         WHERE a.id = c.id AND a.tenant_id = v_auth_tenant;
    ELSE
    WITH base AS (
        SELECT a.id, coalesce(ra.peso_embarque, 0) AS peso
          FROM animais a
          LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
         WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
    )
    UPDATE animais a
       SET valor_venda = CASE
               WHEN v_base <> 'CABECA' AND v_todos_peso AND v_peso_emb > 0
                    THEN round(v_liquido * b.peso / v_peso_emb, 2)
               ELSE round(v_liquido / v_vivos, 2)
           END
      FROM base b
     WHERE a.id = b.id;
    END IF;

    -- Centavos do arredondamento vão para um animal (o de maior valor): a soma fecha com o título.
    SELECT v_liquido - coalesce(sum(a.valor_venda), 0) INTO v_dif
      FROM animais a
     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final;
    IF v_dif <> 0 THEN
        SELECT a.id INTO v_ajuste
          FROM animais a
         WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
         ORDER BY a.valor_venda DESC, a.id
         LIMIT 1;
        UPDATE animais SET valor_venda = valor_venda + v_dif WHERE id = v_ajuste;
    END IF;

    -- PCT-18 (ROM-04): detalhe por animal, por categoria e as linhas de bonificação/desconto
    UPDATE romaneios_animais SET peso_carcaca_kg = NULL, rendimento_pct = NULL, preco_arroba = NULL, valor_bruto = NULL,
           bonificacao = NULL, desconto = NULL, classificacao = NULL
     WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant;
    IF v_base = 'CATEGORIA' THEN
        UPDATE romaneios_animais ra SET valor_bruto = c.bruto, preco_arroba = c.preco
          FROM jsonb_to_recordset(v_calc) AS c(id uuid, bruto numeric, preco numeric)
         WHERE ra.animal_id = c.id AND ra.romaneio_id = p_id AND ra.tenant_id = v_auth_tenant;
    ELSIF v_base = 'ANIMAL' THEN
        UPDATE romaneios_animais ra
           SET peso_carcaca_kg = c.kg, rendimento_pct = c.rend, preco_arroba = c.preco, valor_bruto = c.bruto,
               bonificacao = nullif(c.bon, 0), desconto = nullif(c.des, 0), classificacao = c.classif
          FROM jsonb_to_recordset(v_calc) AS c(id uuid, bruto numeric, preco numeric, kg numeric, bon numeric, des numeric, rend numeric, classif jsonb)
         WHERE ra.animal_id = c.id AND ra.romaneio_id = p_id AND ra.tenant_id = v_auth_tenant;
    END IF;
    DELETE FROM romaneio_acerto_categorias WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant;
    DELETE FROM romaneio_acerto_ajustes WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant;
    IF v_base = 'CATEGORIA' THEN
        INSERT INTO romaneio_acerto_categorias (tenant_id, romaneio_id, categoria, cabecas, peso_carcaca_kg, preco_arroba, valor)
        SELECT v_auth_tenant, p_id, btrim(c.categoria), c.cabecas, c.peso_carcaca_kg, c.preco_arroba,
               round(c.peso_carcaca_kg / 15 * c.preco_arroba, 2)
          FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text, cabecas int, peso_carcaca_kg numeric, preco_arroba numeric);
    END IF;
    IF v_ajustes IS NOT NULL THEN
        INSERT INTO romaneio_acerto_ajustes (tenant_id, romaneio_id, tipo, descricao, valor)
        SELECT v_auth_tenant, p_id, upper(j.tipo), btrim(j.descricao), round(j.valor, 2)
          FROM jsonb_to_recordset(v_ajustes) AS j(tipo text, descricao text, valor numeric);
    ELSE
        IF v_g_bonus > 0 THEN
            INSERT INTO romaneio_acerto_ajustes (tenant_id, romaneio_id, tipo, descricao, valor) VALUES (v_auth_tenant, p_id, 'BONIFICACAO', 'Bonificações', v_g_bonus);
        END IF;
        IF v_g_desc > 0 THEN
            INSERT INTO romaneio_acerto_ajustes (tenant_id, romaneio_id, tipo, descricao, valor) VALUES (v_auth_tenant, p_id, 'DESCONTO', 'Descontos', v_g_desc);
        END IF;
    END IF;

    -- ── Romaneio ─────────────────────────────────────────────────────────────
    UPDATE romaneios
       SET acerto_data         = v_data,
           acerto_base         = v_base,
           peso_carcaca_kg     = v_carcaca,
           peso_vivo_acerto_kg = v_peso_vivo,
           rendimento_real_pct = v_rend,
           preco_acerto        = v_preco,
           valor_bruto         = v_bruto,
           valor_bonificacoes  = v_bonus,
           valor_descontos     = v_desc,
           funrural_pct        = v_funrural_pct,
           valor_funrural      = v_funrural,
           valor_liquido       = v_liquido,
           funrural_base       = v_funrural_base,
           cabecas_abatidas    = v_cab_inf,
           divergencia_cabecas = CASE WHEN v_cab_inf IS NOT NULL AND v_cab_inf <> v_vivos THEN v_cab_inf - v_vivos END,
           divergencia_motivo  = v_motivo_div,
           acerto_vencimento   = v_venc,
           acerto_observacao   = v_obs,
           acerto_por          = auth.uid(),
           acerto_em           = now(),
           contrato_id         = v_contrato
     WHERE id = p_id AND tenant_id = v_auth_tenant;

    -- A nota que saiu no embarque passa a cumprir o contrato; o volume entregue vem do acerto, não das cabeças da nota.
    IF v_contrato IS NOT NULL THEN
        UPDATE public.notas_saida SET contrato_id = v_contrato
         WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND status IS DISTINCT FROM 'canceled' AND contrato_id IS DISTINCT FROM v_contrato;
        PERFORM public.fn_contrato_recalcular_entrega(v_contrato);
    END IF;
    IF v_rom.contrato_id IS NOT NULL AND v_rom.contrato_id IS DISTINCT FROM v_contrato THEN
        UPDATE public.notas_saida SET contrato_id = NULL
         WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND contrato_id = v_rom.contrato_id;
        PERFORM public.fn_contrato_recalcular_entrega(v_rom.contrato_id);
    END IF;

    -- ROM-05: nota emitida no embarque, pelo valor estimado: mostra quanto falta (ou sobra) para o acerto.
    v_dif_nota := public.fn_romaneio_nota_diferenca(p_id);

    RETURN jsonb_build_object(
        'valor_bruto', v_bruto,
        'valor_liquido', v_liquido,
        'valor_estimado', v_rom.valor_estimado,
        'arrobas', round(coalesce(v_arrobas, 0), 2),
        'rendimento_real_pct', v_rend,
        'animais', v_vivos,
        'vencimento', v_venc,
        'titulo_criado', v_titulo_novo,
        'base', v_base,
        'nota_diferenca', v_dif_nota,
        'divergencia_cabecas', CASE WHEN v_cab_inf IS NOT NULL AND v_cab_inf <> v_vivos THEN v_cab_inf - v_vivos END
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.registrar_nota_saida(p_nota jsonb, p_itens jsonb DEFAULT '[]'::jsonb, p_titulos jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := (p_nota->>'tenant_id')::uuid;
    v_fazenda uuid := nullif(p_nota->>'fazenda_id', '')::uuid;
    v_num     text := nullif(trim(p_nota->>'numero_nota'), '');
    v_id      uuid;
    v_origem  text;
    v_romaneio uuid := nullif(p_nota->>'romaneio_id', '')::uuid;
    v_pedido  uuid := nullif(p_nota->>'pedido_id', '')::uuid;
    v_total_titulos numeric := 0;
    v_cred    jsonb;
    v_ped_ok  boolean := false;
    v_pedido_falhou boolean := false;
    v_n       int;
    v_rom     public.romaneios%ROWTYPE;
    v_pnum    text;
    v_cat     uuid;
    v_grupo   uuid := gen_random_uuid();
    v_q       numeric;
    v_u       text;
    v_pr      numeric;
    v_base    text;
    v_desc    text;
    -- PCT-35b (VEN-09/VEN-12)
    v_chave   text := nullif(regexp_replace(coalesce(p_nota->>'chave_acesso', ''), '\D', '', 'g'), '');
    v_cfop    text := nullif(btrim(coalesce(p_nota->>'cfop', '')), '');
    v_frete   numeric := coalesce(nullif(p_nota->>'valor_frete', '')::numeric, 0);
    v_transp  uuid := nullif(p_nota->>'transportadora_id', '')::uuid;
    v_fpc     text := nullif(p_nota->>'frete_por_conta', '');
    v_comis   uuid;
    v_pct     numeric;
    v_vcom    numeric;
    v_cbase   text;
    v_cmodo   text;
    v_venc    date;
    -- ROM-05: complemento da nota emitida no embarque
    v_compl   public.notas_saida%ROWTYPE;
    v_eh_compl boolean := false;
    v_falta   numeric;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF v_tenant IS NULL OR (v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(v_tenant)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar notas de saída.' USING ERRCODE = '42501';
    END IF;
    -- Sem a RLS, tudo que vem no payload precisa ser do tenant da sessão.
    IF v_fazenda IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = v_fazenda AND f.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Fazenda inválida para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.parceiros c WHERE c.id = (p_nota->>'cliente_id')::uuid AND c.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Cliente inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_romaneio IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = v_romaneio AND r.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Romaneio inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_romaneio IS NOT NULL THEN
        PERFORM 1 FROM public.romaneios r WHERE r.id = v_romaneio FOR UPDATE;
        SELECT * INTO v_compl FROM public.notas_saida n
         WHERE n.tenant_id = v_tenant AND n.romaneio_id = v_romaneio AND n.status IS DISTINCT FROM 'canceled'
         ORDER BY n.created_at LIMIT 1;
        v_eh_compl := FOUND;
        IF v_eh_compl THEN
            v_falta := -COALESCE(public.fn_romaneio_nota_diferenca(v_romaneio), 0);
            IF NOT EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = v_romaneio AND r.acerto_data IS NOT NULL) OR v_falta <= 0.05 THEN
                RAISE EXCEPTION 'NOTA_REPETIDA: este romaneio já tem a nota % e não há diferença a complementar.', v_compl.numero_nota USING ERRCODE = 'P0001';
            END IF;
            IF (p_nota->>'valor_total')::numeric > v_falta + 0.05 THEN
                RAISE EXCEPTION 'O complemento é de no máximo R$ % (diferença entre o acerto e as notas já emitidas).', public.fmt_brl(v_falta) USING ERRCODE = 'P0001';
            END IF;
        ELSIF EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = v_romaneio
                         AND (r.status NOT IN ('Pendente', 'Em Trânsito', 'Concluído') OR r.tipo_destino NOT IN ('VENDA', 'ABATE'))) THEN
            RAISE EXCEPTION 'Só romaneio de venda ou abate, não cancelado, tem nota de saída.' USING ERRCODE = 'P0001';
        END IF;
    END IF;
    /*lote7*/
    IF v_romaneio IS NULL AND EXISTS (
        SELECT 1 FROM jsonb_array_elements(COALESCE(p_itens, '[]'::jsonb)) i
          LEFT JOIN public.produtos pr ON pr.id = nullif(i->>'produto_id', '')::uuid AND pr.tenant_id = v_tenant
         WHERE regexp_replace(COALESCE(nullif(i->>'ncm', ''), pr.ncm, ''), '\D', '', 'g') LIKE '0102%'
            -- VEN-03: animal cadastrado sem NCM também é gado, quando sai por cabeça ou arroba
            OR (COALESCE(nullif(i->>'ncm', ''), pr.ncm, '') = ''
                AND lower(btrim(COALESCE(nullif(i->>'unidade', ''), pr.unidade, ''))) IN ('cab', 'cabeça', 'cabeca', 'cabeças', 'cabecas', '@', 'arroba', 'arrobas')
                AND lower(COALESCE(nullif(i->>'descricao', ''), pr.nome, '')) ~ '\m(bois?|vacas?|novilh[ao]s?|garrotes?|bezerr[ao]s?|touros?|bovinos?|gado)\M')) THEN
        RAISE EXCEPTION 'Gado só pode ser vendido por romaneio de embarque: monte o romaneio e emita a nota a partir dele.' USING ERRCODE = 'P0001';
    END IF;
    IF v_pedido IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.pedidos_venda p WHERE p.id = v_pedido AND p.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Pedido inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF nullif(p_nota->>'contrato_id', '') IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.contratos k WHERE k.id = (p_nota->>'contrato_id')::uuid AND k.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Contrato inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_transp IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.parceiros t WHERE t.id = v_transp AND t.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Transportadora inválida para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_frete < 0 THEN RAISE EXCEPTION 'O valor do frete não pode ser negativo.' USING ERRCODE = '22023'; END IF;
    IF v_fpc IS NOT NULL AND v_fpc NOT IN ('EMITENTE', 'DESTINATARIO') THEN
        RAISE EXCEPTION 'Frete por conta de: use EMITENTE ou DESTINATARIO.' USING ERRCODE = '22023';
    END IF;
    IF v_chave IS NOT NULL THEN
        IF NOT public.fn_chave_acesso_valida(v_chave) THEN
            RAISE EXCEPTION 'CHAVE_INVALIDA: a chave de acesso deve ter 44 dígitos com dígito verificador correto.' USING ERRCODE = '22023';
        END IF;
        IF EXISTS (SELECT 1 FROM public.notas_saida x WHERE x.tenant_id = v_tenant AND x.chave_acesso = v_chave) THEN
            RAISE EXCEPTION 'CHAVE_REPETIDA: já existe uma nota com esta chave de acesso.' USING ERRCODE = '23505';
        END IF;
    END IF;
    IF v_cfop IS NOT NULL AND v_cfop !~ '^[0-9]{4}$' THEN
        RAISE EXCEPTION 'O CFOP deve ter 4 dígitos.' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(COALESCE(p_itens, '[]'::jsonb)) i
                WHERE (nullif(i->>'produto_id', '') IS NOT NULL
                       AND NOT EXISTS (SELECT 1 FROM public.produtos pr WHERE pr.id = (i->>'produto_id')::uuid AND pr.tenant_id = v_tenant))
                   OR (nullif(i->>'deposito_id', '') IS NOT NULL
                       AND NOT EXISTS (SELECT 1 FROM public.depositos dp WHERE dp.id = (i->>'deposito_id')::uuid AND dp.tenant_id = v_tenant))) THEN
        RAISE EXCEPTION 'Produto ou depósito inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;

    PERFORM public.validar_cliente_para_venda((p_nota->>'cliente_id')::uuid);
    IF v_num IS NULL THEN
        v_num := public.proximo_numero_documento(v_tenant, 'nota_saida');
    END IF;

    IF EXISTS (SELECT 1 FROM public.notas_saida
                WHERE tenant_id = v_tenant AND cliente_id = (p_nota->>'cliente_id')::uuid
                  AND numero_nota = v_num AND coalesce(serie, '') = coalesce(p_nota->>'serie', '')
                  AND coalesce(modelo_fiscal, '') = coalesce(p_nota->>'modelo_fiscal', '')
                  AND status <> 'canceled') THEN
        RAISE EXCEPTION 'Já existe uma nota com o número %, série % e modelo % para este cliente.',
            v_num, coalesce(nullif(p_nota->>'serie', ''), 's/n'), coalesce(p_nota->>'modelo_fiscal', '');
    END IF;

    -- FIN-06: as parcelas têm de fechar com o líquido da nota (com ou sem o Funrural já descontado).
    IF jsonb_typeof(p_titulos) = 'array' AND jsonb_array_length(p_titulos) > 0 THEN
        DECLARE
            v_soma numeric;
            v_liq numeric := COALESCE(nullif(p_nota->>'valor_liquido', '')::numeric, nullif(p_nota->>'valor_total', '')::numeric, 0);
            v_fun numeric := COALESCE(nullif(p_nota->>'funrural_retido', '')::numeric, 0);
        BEGIN
            SELECT COALESCE(SUM((t->>'valor_total')::numeric), 0) INTO v_soma FROM jsonb_array_elements(p_titulos) t;
            IF abs(v_soma - v_liq) > 0.05 AND abs(v_soma - (v_liq - v_fun)) > 0.05 THEN
                RAISE EXCEPTION 'PARCELAS_DIFEREM: as parcelas somam R$ % e o líquido da nota é R$ %. Ajuste as parcelas.',
                    public.fmt_brl(v_soma), public.fmt_brl(v_liq) USING ERRCODE = '22023';
            END IF;
        END;
    END IF;

    -- Limite de crédito: só vale para o que vai a prazo (título com vencimento futuro).
    SELECT COALESCE(SUM((t->>'valor_total')::numeric) FILTER (WHERE (t->>'data_vencimento')::date > public.fn_hoje()), 0)
      INTO v_total_titulos FROM jsonb_array_elements(p_titulos) t;
    -- FIN-11: o limite de crédito vale também para a venda de gado (nota de romaneio) a prazo.
    IF v_total_titulos > 0 THEN
        v_cred := public.verificar_credito_cliente((p_nota->>'cliente_id')::uuid, v_total_titulos);
        IF (v_cred->>'excede')::boolean THEN
            RAISE EXCEPTION 'Limite de crédito excedido: limite R$ %, em aberto R$ %, parcelas a prazo desta nota R$ %. Ajuste o limite do cliente ou receba à vista.',
                public.fmt_brl((v_cred->>'limite')::numeric),
                public.fmt_brl((v_cred->>'em_aberto')::numeric),
                public.fmt_brl((v_cred->>'novo')::numeric);
        END IF;
    END IF;

    INSERT INTO public.notas_saida (
        numero_nota, serie, cliente_id, natureza_operacao, data_emissao, valor_total, transportadora,
        observacoes, status, iss_retido, irrf_retido, csll_retido, pis_retido, cofins_retido, inss_retido,
        valor_liquido, modelo_fiscal, pedido_id, romaneio_id, funrural_retido, contrato_id, tenant_id, fazenda_id,
        chave_acesso, cfop, data_autorizacao, valor_frete, transportadora_id, frete_por_conta)
    SELECT v_num, r.serie, r.cliente_id, r.natureza_operacao, COALESCE(r.data_emissao, public.fn_hoje()),
           r.valor_total, r.transportadora, r.observacoes, COALESCE(r.status, 'authorized'),
           COALESCE(r.iss_retido, 0), COALESCE(r.irrf_retido, 0), COALESCE(r.csll_retido, 0),
           COALESCE(r.pis_retido, 0), COALESCE(r.cofins_retido, 0), COALESCE(r.inss_retido, 0),
           COALESCE(r.valor_liquido, 0), COALESCE(r.modelo_fiscal, '55'), r.pedido_id, r.romaneio_id,
           COALESCE(r.funrural_retido, 0), r.contrato_id, r.tenant_id, r.fazenda_id,
           v_chave, v_cfop, r.data_autorizacao, NULLIF(v_frete, 0), v_transp, v_fpc
      FROM jsonb_populate_record(null::public.notas_saida, p_nota) r
    RETURNING id INTO v_id;

    v_origem := 'Nota Fiscal Saída ' || v_num || ' #' || left(v_id::text, 8);

    IF v_romaneio IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.romaneios WHERE id = v_romaneio AND nullif(trim(coalesce(gta_numero, '')), '') IS NOT NULL) THEN
            RAISE EXCEPTION 'O romaneio não tem GTA: informe o número da GTA no romaneio antes de emitir a nota.';
        END IF;
        -- O título nasceu no acerto do romaneio: a nota só se liga a ele.
        UPDATE public.contas_receber SET nota_saida_id = v_id
         WHERE tenant_id = v_tenant AND romaneio_id = v_romaneio AND NOT v_eh_compl;
        IF v_eh_compl THEN
            UPDATE public.notas_saida SET nota_complementada_id = v_compl.id WHERE id = v_id;
        END IF;

        -- PCT-26 (VEN-01): a nota do romaneio grava UM item na unidade em que o acerto foi fechado
        -- (@ de carcaça, kg vivo ou cabeça): é dele que o contrato tira o volume entregue.
        -- Fica fora do bloco BEGIN..EXCEPTION do pedido, para não sumir junto com ele.
        SELECT * INTO v_rom FROM public.romaneios WHERE id = v_romaneio;
        SELECT h.quantidade, h.unidade, h.base_peso, h.preco_unitario, h.descricao
          INTO v_q, v_u, v_base, v_pr, v_desc
          FROM public.fn_romaneio_item_nota(v_romaneio, (p_nota->>'valor_total')::numeric) h;
        IF v_eh_compl THEN
            v_desc := 'Complemento de valor da nota ' || v_compl.numero_nota || ' - ' || v_desc;
            -- O volume já contou na primeira nota; se ela saiu por cabeça (antes do acerto), o contrato conta as @ aqui.
            IF EXISTS (SELECT 1 FROM public.notas_saida_itens i JOIN public.notas_saida n2 ON n2.id = i.nota_id
                        WHERE n2.romaneio_id = v_romaneio AND n2.id <> v_id AND n2.status IS DISTINCT FROM 'canceled' AND i.unidade IN ('@', 'kg')) THEN
                v_q := 1; v_u := 'un'; v_base := NULL;
            END IF;
            v_pr := round((p_nota->>'valor_total')::numeric / v_q, 4);
        END IF;
        INSERT INTO public.notas_saida_itens (tenant_id, nota_id, produto_id, deposito_id, descricao, quantidade,
                                              unidade, base_peso, preco_unitario, desconto, despesa_adicional, total)
        VALUES (v_tenant, v_id, NULL, NULL, v_desc, v_q, v_u, v_base, v_pr, 0, 0, (p_nota->>'valor_total')::numeric);

        -- A venda de animais também ganha o pedido (entregue), para a cadeia
        -- Pedido -> Nota -> Título aparecer completa em Vendas. Se o perfil não puder criar
        -- pedidos, a nota segue sem ele.
        IF v_eh_compl THEN
            v_pedido := v_compl.pedido_id;
            UPDATE public.notas_saida SET pedido_id = v_pedido WHERE id = v_id;
        ELSIF v_pedido IS NULL THEN
            BEGIN
                v_pnum := public.proximo_numero_documento(v_tenant, 'pedido_venda');
                INSERT INTO public.pedidos_venda (numero_pedido, cliente_id, quantidade, unidade, valor_total,
                        data_pedido, status, placa_veiculo, numero_gta, observacoes, romaneio_id, tenant_id, fazenda_id)
                VALUES (v_pnum, (p_nota->>'cliente_id')::uuid, v_rom.animais_qtd, 'cab', (p_nota->>'valor_total')::numeric,
                        COALESCE(v_rom.data, public.fn_hoje()), 'delivered', v_rom.placa, v_rom.gta_numero,
                        'Gerado do romaneio ' || v_rom.codigo, v_romaneio, v_tenant, v_fazenda)
                RETURNING id INTO v_pedido;
                -- Item do pedido: o mesmo da nota (unidade em que o acerto foi fechado).
                INSERT INTO public.pedidos_venda_itens (tenant_id, pedido_id, descricao, quantidade, unidade,
                                                        preco_unitario, desconto, total)
                VALUES (v_tenant, v_pedido, v_desc, v_q, v_u, v_pr, 0, (p_nota->>'valor_total')::numeric);
                UPDATE public.notas_saida SET pedido_id = v_pedido WHERE id = v_id;
            EXCEPTION WHEN OTHERS THEN
                -- a nota segue sem o pedido (acessório), mas o motivo não se perde: log no banco e aviso na tela
                RAISE WARNING 'registrar_nota_saida: pedido do romaneio % não foi gerado: %', v_romaneio, SQLERRM;
                v_pedido_falhou := true;
                v_pedido := NULL;
            END;
        END IF;
    ELSE
        INSERT INTO public.notas_saida_itens (tenant_id, nota_id, produto_id, deposito_id, descricao, ncm,
                                              quantidade, unidade, preco_unitario, desconto, despesa_adicional, total)
        SELECT v_tenant, v_id, nullif(i->>'produto_id', '')::uuid, nullif(i->>'deposito_id', '')::uuid,
               i->>'descricao', i->>'ncm', (i->>'quantidade')::numeric, i->>'unidade',
               COALESCE((i->>'preco_unitario')::numeric, 0), COALESCE((i->>'desconto')::numeric, 0),
               COALESCE((i->>'despesa_adicional')::numeric, 0), COALESCE((i->>'total')::numeric, 0)
          FROM jsonb_array_elements(p_itens) i
         WHERE nullif(i->>'produto_id', '') IS NOT NULL AND (i->>'quantidade')::numeric > 0;

        -- Baixa de estoque (o razão recusa saldo insuficiente e aborta tudo).
        INSERT INTO public.movimentacoes_estoque (tenant_id, fazenda_id, produto_id, tipo, quantidade,
                data_movimentacao, origem_destino, responsavel, deposito_id, custo_unitario, origem)
        SELECT v_tenant, v_fazenda, (i->>'produto_id')::uuid, 'SAIDA',
               (i->>'quantidade')::numeric * COALESCE(NULLIF((i->>'embalagem_fator')::numeric, 0), 1),
               COALESCE((p_nota->>'data_emissao')::date, public.fn_hoje()), v_origem, 'Sistema',
               nullif(i->>'deposito_id', '')::uuid,
               COALESCE((i->>'preco_unitario')::numeric, 0) / COALESCE(NULLIF((i->>'embalagem_fator')::numeric, 0), 1),
               'VENDA'
          FROM jsonb_array_elements(p_itens) i
         WHERE nullif(i->>'produto_id', '') IS NOT NULL AND (i->>'quantidade')::numeric > 0
           AND COALESCE((i->>'is_storable')::boolean, false);

        -- PCT-16 (FIN-08): categoria de receita ligada à categoria do produto de maior valor; sem ela, Receita Operacional.
        SELECT COALESCE(s.categoria_financeira_id, c.categoria_financeira_id) INTO v_cat
          FROM public.notas_saida_itens i
          JOIN public.produtos pr ON pr.id = i.produto_id
          LEFT JOIN public.categorias_sistema c ON c.id = pr.categoria_id
          LEFT JOIN public.categorias_sistema s ON s.id = pr.subcategoria_id
         WHERE i.nota_id = v_id ORDER BY i.total DESC, i.id LIMIT 1;
        -- a mesma ligação serve à compra: aqui só vale se for categoria de receita
        IF v_cat IS NULL OR NOT EXISTS (SELECT 1 FROM public.categorias_sistema x
                                         WHERE x.id = v_cat AND x.tenant_id = v_tenant AND x.tipo_financeiro = 'RECEITA') THEN
            v_cat := public.fn_categoria_financeira(v_tenant, 'Receita Operacional', '#10b981');
        END IF;

        INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, nota_saida_id,
                valor_total, data_vencimento, status, metodo_recebimento,
                categoria_id, data_emissao, documento, parcela_num, parcela_total, grupo_parcelas)
        SELECT v_tenant, v_fazenda, (p_nota->>'cliente_id')::uuid, 'NF Saída ' || v_num || ' - ' || COALESCE(t->>'descricao', 'Parcela'), v_id,
               (t->>'valor_total')::numeric, (t->>'data_vencimento')::date, 'PENDENTE',
               COALESCE(t->>'metodo_recebimento', 'Boleto'),
               v_cat, COALESCE(nullif(p_nota->>'data_emissao', '')::date, public.fn_hoje()),
               v_num || COALESCE('/' || nullif(btrim(p_nota->>'serie'), ''), ''), x.ord::int,
               jsonb_array_length(p_titulos), v_grupo
          FROM jsonb_array_elements(p_titulos) WITH ORDINALITY AS x(t, ord);
        GET DIAGNOSTICS v_n = ROW_COUNT;
        IF v_n <> jsonb_array_length(COALESCE(p_titulos, '[]'::jsonb)) THEN
            RAISE EXCEPTION 'Os títulos a receber da nota não foram todos gravados (%/%).', v_n, jsonb_array_length(p_titulos);
        END IF;
    END IF;

    -- PCT-35b (VEN-09): comissão do pedido e frete por conta do emitente viram contas a pagar ligadas à nota.
    IF v_pedido IS NOT NULL AND v_romaneio IS NULL THEN
        SELECT p.comissionado_id, p.comissao_percentual, p.comissao_base, p.comissao_modo
          INTO v_comis, v_pct, v_cbase, v_cmodo FROM public.pedidos_venda p WHERE p.id = v_pedido AND p.tenant_id = v_tenant;
        IF v_comis IS NOT NULL AND COALESCE(v_pct, 0) > 0 THEN
            -- FIN-13: base bruta ou líquida (sem o Funrural retido) e vencimento na emissão ou parcela a parcela.
            v_vcom := (p_nota->>'valor_total')::numeric
                      - CASE WHEN v_cbase = 'LIQUIDO' THEN coalesce(nullif(p_nota->>'funrural_retido', '')::numeric, 0) ELSE 0 END;
            SELECT min(c.data_vencimento) INTO v_venc FROM public.contas_receber c WHERE c.nota_saida_id = v_id;
            PERFORM public.fn_gerar_comissao_pagar(v_tenant, v_fazenda, v_comis, v_pct, v_vcom, v_cmodo,
                    'Comissão ' || v_pct || '% - NF Saída ' || v_num, v_num,
                    COALESCE(nullif(p_nota->>'data_emissao', '')::date, public.fn_hoje()), v_id, NULL, v_venc);
        END IF;
    END IF;
    IF v_fpc = 'EMITENTE' AND v_frete > 0 AND v_transp IS NOT NULL THEN
        SELECT min(c.data_vencimento) INTO v_venc FROM public.contas_receber c WHERE c.nota_saida_id = v_id;
        INSERT INTO public.contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status,
                                         categoria_id, data_emissao, documento, nota_saida_id)
        VALUES (v_tenant, v_fazenda, v_transp, 'Frete - NF Saída ' || v_num, v_frete, COALESCE(v_venc, public.fn_hoje()), 'PENDENTE',
                public.fn_categoria_financeira(v_tenant, 'Fretes sobre Vendas', '#0ea5e9'),
                COALESCE(nullif(p_nota->>'data_emissao', '')::date, public.fn_hoje()), v_num, v_id);
    END IF;

    -- Nota de um pedido: o pedido passa a entregue (se o perfil puder alterá-lo).
    IF v_pedido IS NOT NULL THEN
        -- FIN-09: o pedido só vira "entregue" quando as notas cobrem todos os itens; antes disso segue pendente
        -- (faturamento parcial). Pedido de romaneio mantém a regra antiga (uma nota fecha).
        UPDATE public.pedidos_venda SET status = 'delivered'
         WHERE id = v_pedido AND tenant_id = v_tenant AND status = 'pending'
           AND (v_romaneio IS NOT NULL OR romaneio_id IS NOT NULL OR public.fn_pedido_totalmente_faturado(v_pedido, v_tenant, NULL));
        GET DIAGNOSTICS v_n = ROW_COUNT;
        v_ped_ok := v_n > 0 OR NOT EXISTS (SELECT 1 FROM public.pedidos_venda WHERE id = v_pedido AND status = 'pending')
                    OR NOT public.fn_pedido_totalmente_faturado(v_pedido, v_tenant, NULL);
    ELSE
        v_ped_ok := true;
    END IF;

    RETURN jsonb_build_object('id', v_id, 'numero_nota', v_num, 'pedido_atualizado', v_ped_ok,
                              'pedido_romaneio_falhou', v_pedido_falhou);
END
$function$;

CREATE OR REPLACE FUNCTION public.registrar_nota_saida_idem(p_chave text, p_nota jsonb, p_itens jsonb DEFAULT '[]'::jsonb, p_titulos jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_dup jsonb; v_out jsonb; v_id uuid; v_rom uuid;
    v_nota numeric; v_base numeric; v_origem text; v_dif numeric;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    v_dup := public.fn_idem_executar(p_chave, 'registrar_nota_saida', v_tenant);
    IF v_dup IS NOT NULL THEN RETURN v_dup; END IF;

    v_out := public.registrar_nota_saida(p_nota, p_itens, p_titulos);

    -- INT-22: so avisa (a nota do produtor sai pelo valor da venda; o liquido so aparece no acerto)
    v_id := (v_out->>'id')::uuid;
    v_rom := nullif(p_nota->>'romaneio_id', '')::uuid;
    IF v_rom IS NOT NULL THEN
        -- ROM-05: soma a nota do embarque e os complementos
        SELECT sum(n.valor_total) INTO v_nota FROM public.notas_saida n
         WHERE n.romaneio_id = v_rom AND n.tenant_id = v_tenant AND n.status IS DISTINCT FROM 'canceled';
        SELECT CASE WHEN coalesce(r.valor_bruto, 0) > 0 THEN coalesce(r.valor_bruto, 0) + coalesce(r.valor_bonificacoes, 0) ELSE coalesce(r.valor_estimado, 0) END,
               CASE WHEN coalesce(r.valor_bruto, 0) > 0 THEN 'acerto' ELSE 'estimado' END
          INTO v_base, v_origem FROM public.romaneios r WHERE r.id = v_rom AND r.tenant_id = v_tenant;
        IF v_base IS NOT NULL AND v_base > 0 AND v_nota IS NOT NULL THEN
            v_dif := round(v_nota - v_base, 2);
            PERFORM public.fn_romaneio_nota_diferenca(v_rom);
            IF abs(v_dif) > 0.05 THEN
                v_out := v_out || jsonb_build_object('aviso_divergencia', jsonb_build_object(
                    'valor_nota', v_nota, 'base_acerto', round(v_base, 2), 'base_origem', v_origem, 'diferenca', v_dif));
            END IF;
        END IF;
    END IF;

    UPDATE public.operacao_idempotencia SET resultado = v_out WHERE tenant_id = v_tenant AND chave = p_chave;
    RETURN v_out || jsonb_build_object('duplicado', false);
END $function$;

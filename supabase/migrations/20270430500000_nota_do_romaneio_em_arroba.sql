-- Lote 8 (ROM-01): acerto por animal ou por categoria também apura carcaça, mas a nota saía em "cabeças" e o contrato
-- em arroba ficava com zero entregue. Havendo carcaça apurada, a nota sai em @ com o preço médio do acerto.
-- O contrato passa a apontar o que foi entregue em unidade que não dá para converter (cabeça ou peso vivo).

do $guarda$
begin
  if md5(pg_get_functiondef('public.fn_romaneio_item_nota(uuid,numeric)'::regprocedure)) <> 'd96d62a8ec3307436f5e2214fd1dc780' then
    raise exception 'fn_romaneio_item_nota mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.contrato_situacao_entrega(uuid)'::regprocedure)) <> '5bb5603024b987aa2fe56ae504a39948' then
    raise exception 'contrato_situacao_entrega mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

-- ROM-01
CREATE OR REPLACE FUNCTION public.fn_romaneio_item_nota(p_romaneio_id uuid, p_valor numeric)
 RETURNS TABLE(quantidade numeric, unidade text, base_peso text, preco_unitario numeric, descricao text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
    SELECT x.q, x.u,
           CASE x.u WHEN 'kg' THEN 'VIVO' WHEN '@' THEN 'CARCACA' ELSE NULL END,
           CASE WHEN x.u IN ('@', 'kg') AND COALESCE(r.preco_acerto, 0) > 0 THEN r.preco_acerto
                ELSE round(p_valor / GREATEST(COALESCE(r.animais_qtd, 1), 1), 2) END,
           'Animais - romaneio ' || r.codigo || ': ' || COALESCE(r.animais_qtd, 0) || ' cab.'
           || CASE WHEN x.u = '@'
                   THEN ', ' || round(r.peso_carcaca_kg) || ' kg de carcaça'
                        || COALESCE(', rendimento ' || round(r.rendimento_real_pct, 1) || '%', '')
                   WHEN x.u = 'kg'
                   THEN ', ' || round(r.peso_vivo_acerto_kg) || ' kg vivos'
                   ELSE '' END
      FROM public.romaneios r
     CROSS JOIN LATERAL (
        SELECT CASE
                 WHEN r.acerto_base IN ('CARCACA', 'ANIMAL', 'CATEGORIA') AND COALESCE(r.peso_carcaca_kg, 0) > 0 THEN round(r.peso_carcaca_kg / 15, 3)
                 WHEN r.acerto_base = 'PESO_VIVO' AND COALESCE(r.peso_vivo_acerto_kg, 0) > 0 THEN r.peso_vivo_acerto_kg
                 ELSE GREATEST(COALESCE(r.animais_qtd, 1), 1)::numeric END AS q,
               CASE
                 WHEN r.acerto_base IN ('CARCACA', 'ANIMAL', 'CATEGORIA') AND COALESCE(r.peso_carcaca_kg, 0) > 0 THEN '@'
                 WHEN r.acerto_base = 'PESO_VIVO' AND COALESCE(r.peso_vivo_acerto_kg, 0) > 0 THEN 'kg'
                 ELSE 'cab' END AS u
     ) x
     WHERE r.id = p_romaneio_id
$function$;

-- ROM-01: entregas que não viraram a unidade do contrato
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

-- Contratos com nota: refaz o volume entregue.
do $r$
declare k record;
begin
  for k in select distinct contrato_id as id from public.notas_saida where contrato_id is not null loop
    perform public.fn_contrato_recalcular_entrega(k.id);
  end loop;
end $r$;

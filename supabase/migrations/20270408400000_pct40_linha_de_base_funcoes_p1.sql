-- PCT-40 / INT-29: LINHA DE BASE das funcoes (parte 1 de 1).
-- Recria, POR INTEIRO, o corpo VIVO (capturado do banco em 2026-12-17) de 1 funcoes cujo
-- corpo divergia de supabase/migrations (ou que so existiam no banco). Nao muda comportamento: o corpo e o que ja roda.
-- Reaplicar sobre o banco vivo e inocuo (md5 de pg_get_functiondef e ACLs identicos - ver relatorio INT-29).
-- GUARDA: aborta se alguma destas funcoes mudou depois da captura (nem a definicao capturada, nem a ja-recriada).
do $guarda$
declare
  v record;
  v_oid oid;
  v_md5 text;
begin
  for v in select * from (values
    ('trg_historico_mov_data_valida', '', '5ac53bd561de1f9bb9aa37b8e307b0af')
  ) as t(nome, tipos, md5_esperado)
  loop
    v_oid := to_regprocedure('public.' || v.nome || '(' || v.tipos || ')');
    if v_oid is null then
      raise exception 'baseline PCT-40: funcao public.%(%) nao existe mais', v.nome, v.tipos;
    end if;
    v_md5 := md5(pg_get_functiondef(v_oid));
    if v_md5 <> v.md5_esperado then
      raise exception 'baseline PCT-40: public.%(%) mudou desde a captura (md5 % <> %); regenere com scripts/gerar-linha-de-base-funcoes.cjs', v.nome, v.tipos, v_md5, v.md5_esperado;
    end if;
  end loop;
end
$guarda$;

-- trg_historico_mov_data_valida()  [logica]  md5 vivo 5ac53bd561de1f9bb9aa37b8e307b0af
CREATE OR REPLACE FUNCTION public.trg_historico_mov_data_valida()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_data    date := (NEW.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date;
  v_entrada date;
  v_ultima  date;
  v_brinco  text;
BEGIN
  IF NEW.data_movimentacao IS NULL OR NEW.animal_id IS NULL THEN
    RETURN NEW;
  END IF;

  SELECT a.brinco, COALESCE(a.data_entrada, (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date)
    INTO v_brinco, v_entrada
    FROM public.animais a WHERE a.id = NEW.animal_id;

  -- tolerância de fuso: rotinas do servidor que usam public.fn_hoje() (UTC) gravam o dia seguinte depois das 21h em Brasília
  IF v_data > GREATEST(v_hoje, (now() AT TIME ZONE 'UTC')::date) THEN
    RAISE EXCEPTION 'Data da movimentação (%) está no futuro. Informe hoje ou uma data passada.',
      to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
  END IF;
  IF v_entrada IS NOT NULL AND v_data < v_entrada THEN
    RAISE EXCEPTION 'Animal %: a data da movimentação (%) é anterior à entrada dele na fazenda (%).',
      v_brinco, to_char(v_data, 'DD/MM/YYYY'), to_char(v_entrada, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
  END IF;

  SELECT max((h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date)
    INTO v_ultima
    FROM public.historico_movimentacao_animal h
   WHERE h.animal_id = NEW.animal_id AND h.id IS DISTINCT FROM NEW.id;
  -- a ordem vale para entrada/troca de lote; a saída (baixa, romaneio) tem a data do fato e já é conferida por quem baixa
  IF NEW.lote_destino_id IS NOT NULL AND v_ultima IS NOT NULL AND v_data < v_ultima THEN
    RAISE EXCEPTION 'Animal %: a data da movimentação (%) é anterior à última movimentação dele (%). Use uma data igual ou posterior.',
      v_brinco, to_char(v_data, 'DD/MM/YYYY'), to_char(v_ultima, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$function$;
revoke all on function public.trg_historico_mov_data_valida() from public, anon, authenticated, service_role;
grant execute on function public.trg_historico_mov_data_valida() to authenticated, service_role;


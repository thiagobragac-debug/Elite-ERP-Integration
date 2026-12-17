-- PNL-04 (parte da lotação): animal sem peso não conta mais 1 UA (450 kg).
-- Sem peso, usa o peso médio dos animais da mesma categoria no tenant (>0); sem referência, a UA padrão da categoria
-- (bezerro/bezerra 0,3; garrote/novilha 0,6; touro 1,25; demais 1,0). Devolve também `animais_sem_peso`.
-- Edita a definição viva por troca de texto contada (falha se o trecho mudou).
DO $m$
DECLARE
  v_def text;
  v_ant text := $a$CASE WHEN COALESCE(a.peso_atual, 0) > 0 THEN a.peso_atual / 450.0 ELSE 1 END AS ua$a$;
  v_nov text := $a$CASE WHEN COALESCE(a.peso_atual, 0) > 0 THEN a.peso_atual / 450.0
                  ELSE COALESCE(
                    (SELECT AVG(r.peso_atual) / 450.0 FROM public.animais r
                      WHERE r.tenant_id = v_auth_tenant AND r.deleted_at IS NULL AND COALESCE(r.peso_atual, 0) > 0
                        AND r.categoria IS NOT DISTINCT FROM a.categoria),
                    CASE WHEN a.categoria ILIKE 'bezerr%' THEN 0.3
                         WHEN a.categoria ILIKE 'garrote%' OR a.categoria ILIKE 'novilh%' THEN 0.6
                         WHEN a.categoria ILIKE 'touro%' THEN 1.25
                         ELSE 1.0 END) END AS ua,
             (COALESCE(a.peso_atual, 0) <= 0) AS sem_peso$a$;
  v_k_ant text := $a$'cabecas_total',   (SELECT COUNT(*) FROM animais_ativos),$a$;
  v_k_nov text := $a$'cabecas_total',   (SELECT COUNT(*) FROM animais_ativos),
      'animais_sem_peso', (SELECT COUNT(*) FROM animais_ativos WHERE sem_peso),$a$;
BEGIN
  v_def := pg_get_functiondef('public.get_paddock_lotation_summary(uuid,uuid)'::regprocedure);
  IF md5(v_def) <> '4b41b8775521438ef7fe87a1453d8ac9' THEN
    RAISE EXCEPTION 'get_paddock_lotation_summary mudou desde o ensaio do PNL-04: refazer a partir da definição viva';
  END IF;
  IF (length(v_def) - length(replace(v_def, v_ant, ''))) / length(v_ant) <> 1
     OR (length(v_def) - length(replace(v_def, v_k_ant, ''))) / length(v_k_ant) <> 1 THEN
    RAISE EXCEPTION 'trecho a trocar não é único em get_paddock_lotation_summary';
  END IF;
  EXECUTE replace(replace(v_def, v_ant, v_nov), v_k_ant, v_k_nov);
END
$m$;

REVOKE ALL ON FUNCTION public.get_paddock_lotation_summary(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_paddock_lotation_summary(uuid, uuid) TO authenticated;

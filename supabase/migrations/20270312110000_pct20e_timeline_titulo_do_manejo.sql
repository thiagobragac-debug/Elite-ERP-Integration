-- PCT-20e: a linha do tempo do animal mostrava a castração como "Sanidade: Manejo Sanitário".
-- A castração é gravada em `sanidade` com titulo = 'Castração' e sem produto; a view só olhava o produto.
-- Passa a usar produto, depois o título do manejo, depois o texto genérico. Colunas e ordem iguais às atuais
-- (CREATE OR REPLACE), security_invoker mantido. Nenhum dado é alterado.

CREATE OR REPLACE VIEW public.animal_events_timeline
WITH (security_invoker = true) AS
 SELECT p.id AS event_id,
    p.animal_id,
    p.tenant_id,
    p.fazenda_id,
    'PESAGEM'::text AS event_type,
    ('Pesagem: '::text || p.peso) || ' kg'::text AS title,
    p.data_pesagem AS event_date,
    p.observacao AS description,
    p.created_at
   FROM pesagens p
UNION ALL
 SELECT s.id AS event_id,
    s.animal_id,
    s.tenant_id,
    s.fazenda_id,
    'SANIDADE'::text AS event_type,
    'Sanidade: '::text || COALESCE(NULLIF(btrim(s.produto), ''), NULLIF(btrim(s.titulo), ''), 'Manejo Sanitário'::text) AS title,
    s.data_manejo AS event_date,
    s.observacao AS description,
    s.created_at
   FROM sanidade s
  WHERE s.animal_id IS NOT NULL
UNION ALL
 SELECT r.id AS event_id,
    r.animal_id,
    r.tenant_id,
    r.fazenda_id,
    'REPRODUCAO'::text AS event_type,
    'Reprodutivo: '::text || r.tipo_evento AS title,
    r.data_evento AS event_date,
    r.observacoes AS description,
    r.data_evento::timestamp without time zone AS created_at
   FROM eventos_reprodutivos r;

-- Landing pública: remove do banco o conteúdo de exemplo que as migrations de junho/2026 gravaram como
-- se fosse real (depoimentos com nome e resultado em reais, módulo "Agrícola" que não existe, Open Finance,
-- emissão de CT-e/MDF-e, WhatsApp fictício). Só mexe no que ainda é IGUAL ao exemplo original:
-- texto que o administrador já editou no painel é preservado.
-- Com a lista vazia, a página usa os textos padrão do código (já corrigidos).

ALTER TABLE public.system_settings
  ALTER COLUMN landing_testimonials SET DEFAULT '[]'::jsonb,
  ALTER COLUMN landing_features     SET DEFAULT '[]'::jsonb,
  ALTER COLUMN landing_faq_items    SET DEFAULT '[]'::jsonb,
  ALTER COLUMN landing_whatsapp     SET DEFAULT '',
  ALTER COLUMN landing_hero_subtitle SET DEFAULT 'O ERP rural completo para gestão de rebanho, frota, financeiro e estoque em uma única plataforma integrada.',
  ALTER COLUMN landing_seo_description SET DEFAULT 'O ERP rural completo para gestão de rebanho, frota, financeiro e estoque em uma única plataforma integrada.';

UPDATE public.system_settings
   SET landing_testimonials = '[]'::jsonb
 WHERE landing_testimonials @> '[{"name": "Carlos Mendes"}]'::jsonb
    OR landing_testimonials @> '[{"name": "Adriana Fonseca"}]'::jsonb
    OR landing_testimonials @> '[{"name": "Roberto Pinheiro"}]'::jsonb;

UPDATE public.system_settings
   SET landing_features = '[]'::jsonb
 WHERE landing_features @> '[{"title": "Agrícola & Solo"}]'::jsonb;

UPDATE public.system_settings
   SET landing_faq_items = '[]'::jsonb
 WHERE landing_faq_items @> '[{"q": "Como funciona a integração bancária?"}]'::jsonb
    OR landing_faq_items @> '[{"q": "O sistema emite NF-e e documentos fiscais?"}]'::jsonb;

UPDATE public.system_settings
   SET landing_whatsapp = ''
 WHERE landing_whatsapp = '5511999999999';

UPDATE public.system_settings
   SET landing_hero_subtitle = 'O ERP rural completo para gestão de rebanho, frota, financeiro e estoque em uma única plataforma integrada.'
 WHERE landing_hero_subtitle LIKE '%balança RFID%';

UPDATE public.system_settings
   SET landing_seo_description = 'O ERP rural completo para gestão de rebanho, frota, financeiro e estoque em uma única plataforma integrada.'
 WHERE landing_seo_description LIKE '%balança RFID%';

-- PCT-36 (MER-08 itens 1 e 2): catalogo unico de indicadores de mercado.
-- Antes: a lista vivia em src/lib/marketIndicators.ts e repetida em 3 CHECKs (market_alerts, mercado_cotacoes_cliente,
-- mercado_precos_manuais). Agora: tabela market_indicadores + FK. Nenhuma funcao existente e alterada.
--   COLETA  = serie coletada (CEPEA) ou lancada/importada pelo cliente em mercado_cotacoes_cliente; aceita alerta.
--   MANUAL  = o cliente digita em mercado_precos_manuais (vaca gorda, boi magro, farelo de soja, dolar).
--   INTERNO = calculado dos dados do proprio cliente (diesel = abastecimentos de 30 dias; milho e racao = custo medio do
--             estoque); nao tem serie nem alerta.
-- bezerro_cepea (orfao, 1.000 linhas ate 20/05/2026) fica como COLETA inativa: o historico nao e apagado (decisao do dono).
CREATE TABLE IF NOT EXISTS public.market_indicadores (
    id      text PRIMARY KEY,
    nome    text NOT NULL,
    rotulo  text NOT NULL,
    unidade text NOT NULL,
    fonte   text NOT NULL,
    ativo   boolean NOT NULL DEFAULT true,
    origem  text NOT NULL,
    ordem   integer NOT NULL DEFAULT 100,
    CONSTRAINT market_indicadores_origem CHECK (origem IN ('COLETA', 'MANUAL', 'INTERNO'))
);
ALTER TABLE public.market_indicadores ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS market_indicadores_select ON public.market_indicadores;
CREATE POLICY market_indicadores_select ON public.market_indicadores FOR SELECT TO authenticated USING (true);
REVOKE ALL ON public.market_indicadores FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.market_indicadores TO authenticated;
GRANT ALL ON public.market_indicadores TO service_role;

INSERT INTO public.market_indicadores (id, nome, rotulo, unidade, fonte, ativo, origem, ordem) VALUES
    ('boi_gordo_cepea',  'Boi gordo',      'Boi Gordo (CEPEA) - R$/@',            'R$/@',      'CEPEA/ESALQ',                                'true',  'COLETA',  10),
    ('bezerro_ms_cepea', 'Bezerro MS',     'Bezerro MS (CEPEA) - R$/cabeça',      'R$/cab.',   'CEPEA/ESALQ',                                'true',  'COLETA',  20),
    ('bezerro_sp_cepea', 'Bezerro SP',     'Bezerro SP (CEPEA) - R$/cabeça',      'R$/cab.',   'CEPEA/ESALQ',                                'true',  'COLETA',  30),
    ('milho_cepea',      'Milho',          'Milho (CEPEA) - R$/saca 60kg',        'R$/saca',   'CEPEA/ESALQ',                                'true',  'COLETA',  40),
    ('bezerro_cepea',    'Bezerro (antigo)','Bezerro (CEPEA, série antiga) - R$/cabeça','R$/cab.','CEPEA/ESALQ (série encerrada em 20/05/2026)','false', 'COLETA',  90),
    ('vaca_gorda',       'Vaca gorda',     'Vaca gorda - R$/@',                   'R$/@',      'Digitado por você',                          'true',  'MANUAL',  50),
    ('boi_magro',        'Boi magro',      'Boi magro - R$/@',                    'R$/@',      'Digitado por você',                          'true',  'MANUAL',  60),
    ('farelo_soja',      'Farelo de soja', 'Farelo de soja - R$/saca',            'R$/saca',   'Digitado por você',                          'true',  'MANUAL',  70),
    ('dolar',            'Dólar',          'Dólar - R$',                          'R$',        'Digitado por você',                          'true',  'MANUAL',  80),
    ('diesel_cliente',   'Diesel',         'Diesel (seus abastecimentos) - R$/L', 'R$/L',      'seus abastecimentos dos últimos 30 dias',    'true',  'INTERNO', 110),
    ('milho_cliente',    'Milho do estoque','Milho (custo médio do seu estoque)', 'R$/un.',    'custo médio do seu estoque',                 'true',  'INTERNO', 120),
    ('racao_cliente',    'Ração',          'Ração (custo médio do seu estoque)',  'R$/un.',    'custo médio do seu estoque',                 'true',  'INTERNO', 130)
ON CONFLICT (id) DO NOTHING;

-- so indicador de COLETA entra em alerta e em cotacao do cliente; so MANUAL entra em preco manual
CREATE OR REPLACE FUNCTION public.fn_market_indicador_origem_exigida()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_coluna text := TG_ARGV[0];
    v_origem text := TG_ARGV[1];
    v_id     text := to_jsonb(NEW) ->> v_coluna;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.market_indicadores i WHERE i.id = v_id AND i.origem = v_origem AND (i.ativo OR TG_OP = 'UPDATE')) THEN
        RAISE EXCEPTION 'Indicador "%" não aceita esse tipo de lançamento.', v_id USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$function$;

ALTER TABLE public.market_alerts DROP CONSTRAINT IF EXISTS market_alerts_indicador_valido;
ALTER TABLE public.market_alerts DROP CONSTRAINT IF EXISTS market_alerts_indicador_fk;
ALTER TABLE public.market_alerts ADD CONSTRAINT market_alerts_indicador_fk
    FOREIGN KEY (indicator) REFERENCES public.market_indicadores (id) ON UPDATE CASCADE;
DROP TRIGGER IF EXISTS tg_market_alerts_indicador_coleta ON public.market_alerts;
CREATE TRIGGER tg_market_alerts_indicador_coleta BEFORE INSERT OR UPDATE OF indicator ON public.market_alerts
    FOR EACH ROW EXECUTE FUNCTION public.fn_market_indicador_origem_exigida('indicator', 'COLETA');

ALTER TABLE public.mercado_cotacoes_cliente DROP CONSTRAINT IF EXISTS mercado_cotacoes_cliente_indicador;
ALTER TABLE public.mercado_cotacoes_cliente DROP CONSTRAINT IF EXISTS mercado_cotacoes_cliente_indicador_fk;
ALTER TABLE public.mercado_cotacoes_cliente ADD CONSTRAINT mercado_cotacoes_cliente_indicador_fk
    FOREIGN KEY (indicator) REFERENCES public.market_indicadores (id) ON UPDATE CASCADE;
DROP TRIGGER IF EXISTS tg_mercado_cotacoes_cliente_indicador_coleta ON public.mercado_cotacoes_cliente;
CREATE TRIGGER tg_mercado_cotacoes_cliente_indicador_coleta BEFORE INSERT OR UPDATE OF indicator ON public.mercado_cotacoes_cliente
    FOR EACH ROW EXECUTE FUNCTION public.fn_market_indicador_origem_exigida('indicator', 'COLETA');

ALTER TABLE public.mercado_precos_manuais DROP CONSTRAINT IF EXISTS mercado_precos_manuais_produto;
ALTER TABLE public.mercado_precos_manuais DROP CONSTRAINT IF EXISTS mercado_precos_manuais_produto_fk;
ALTER TABLE public.mercado_precos_manuais ADD CONSTRAINT mercado_precos_manuais_produto_fk
    FOREIGN KEY (produto) REFERENCES public.market_indicadores (id) ON UPDATE CASCADE;
DROP TRIGGER IF EXISTS tg_mercado_preco_manual_origem ON public.mercado_precos_manuais;
CREATE TRIGGER tg_mercado_preco_manual_origem BEFORE INSERT ON public.mercado_precos_manuais
    FOR EACH ROW EXECUTE FUNCTION public.fn_market_indicador_origem_exigida('produto', 'MANUAL');

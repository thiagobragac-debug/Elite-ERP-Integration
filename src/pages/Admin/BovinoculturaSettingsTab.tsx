import React, { useState, useEffect, useRef } from 'react';
import { Info } from 'lucide-react';
import { useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import toast from 'react-hot-toast';
import { CampoNumero } from '../../components/Form/CampoNumero';
import { RENDIMENTO_CARCACA_PADRAO, QUEBRA_JEJUM_PCT_PADRAO } from '../../constants/livestock';
import { AJUSTE_COCHO_PADRAO } from '../../utils/cocho';

// Faixas aceitas (as mesmas que o resolvedor de parâmetros usa: fora delas o valor é descartado).
const LIMITES = {
  rendimentoCarcaca: { min: 40, max: 65, nome: 'Rendimento de carcaça' },
  pesoBoiGordo: { min: 200, max: 1500, nome: 'Peso do boi gordo' },
  idadeBoiGordo: { min: 6, max: 120, nome: 'Idade do boi gordo' },
  pesoVaca: { min: 200, max: 1200, nome: 'Peso da vaca' },
  idadeVaca: { min: 6, max: 120, nome: 'Idade da vaca' },
  // Aptidão para cobertura: as mesmas faixas de fn_matrizes_inaptas_cobertura (servidor).
  diasMinimosPosParto: { min: 0, max: 120, nome: 'Dias mínimos pós-parto' },
  idadeMinimaCoberturaMeses: { min: 0, max: 48, nome: 'Idade mínima para cobertura' },
  pesoMinimoCoberturaKg: { min: 0, max: 700, nome: 'Peso mínimo para cobertura' },
  eccMinimoProtocolo: { min: 0, max: 5, nome: 'ECC mínimo para entrar em protocolo' },
  relacaoTouroVaca: { min: 5, max: 100, nome: 'Fêmeas por touro' },
  diasMinDiagnosticoUltrassom: { min: 14, max: 60, nome: 'Mínimo de dias para ultrassom' },
  diasMinDiagnosticoPalpacao: { min: 30, max: 90, nome: 'Mínimo de dias para palpação' },
  diasAdaptacao: { min: 7, max: 30, nome: 'Dias de adaptação no confinamento' },
  pctTerminacao: { min: 50, max: 99, nome: 'Início da terminação (% do ciclo)' },
  diasAlertaPartoProximo: { min: 1, max: 60, nome: 'Alerta de parto próximo (dias)' },
  diasAlertaDiagnosticoPendente: {
    min: 15,
    max: 90,
    nome: 'Alerta de diagnóstico pendente (dias)',
  },
  diasAlertaVaziaSemCobertura: { min: 7, max: 120, nome: 'Alerta de vazia sem cobertura (dias)' },
  diasAlertaPosPartoSemCobertura: {
    min: 15,
    max: 180,
    nome: 'Alerta de pós-parto sem cobertura (dias)',
  },
  // Seca dos pastos (mesmas faixas de resolverParametrosPecuaria).
  mesSecaInicio: { min: 1, max: 12, nome: 'Mês de início da seca' },
  mesSecaFim: { min: 1, max: 12, nome: 'Mês de fim da seca' },
  capacidadeSecaPct: { min: 20, max: 100, nome: 'Capacidade na seca' },
  carenciaAdubacaoDias: { min: 0, max: 180, nome: 'Carência após adubação' },
  // Resultado do lote (PCT-15): lidos no servidor por fn_pecuaria_parametro.
  custoArrobaSemPerdas: { min: 0, max: 1, nome: 'Custo da @ produzida (com ou sem perdas)' },
  rateioDespesasUA: { min: 0, max: 1, nome: 'Rateio das despesas' },
  diariaOperacionalConfinamento: { min: 0, max: 500, nome: 'Diária operacional do confinamento' },
  custoFixoCabDia: { min: 0, max: 1000, nome: 'Custo fixo por cabeça/dia' },
  // Mercado (PCT-36, MER-11): desconto que traz oferta a prazo a valor à vista.
  taxaDescontoPrazoMes: {
    min: 0,
    max: 10,
    nome: 'Taxa para trazer oferta a prazo a valor à vista',
  },
  // Mercado (PCT-29b): despesa de venda do ponto de equilíbrio, lida no servidor por fn_pecuaria_parametro.
  despesaVendaPct: { min: 0, max: 100, nome: 'Despesa de venda' },
  // Leitura de cocho (PCT-23): as mesmas faixas de resolverParametrosPecuaria.
  cochoAumentoPct: { min: 0, max: 20, nome: 'Aumento com cocho limpo' },
  cochoReducaoLevePct: { min: 0, max: 20, nome: 'Redução com sobra moderada' },
  cochoReducaoAltaPct: { min: 0, max: 30, nome: 'Redução com muita sobra' },
  // GMD (PCT-20): lidos no servidor por fn_gmd_animais.
  gmdJanelaDias: { min: 30, max: 365, nome: 'Janela do GMD' },
  gmdIntervaloMinimoDias: { min: 1, max: 60, nome: 'Intervalo mínimo entre pesagens' },
  // PCT-31 (REB-34): mesma faixa de resolverParametrosPecuaria.
  quebraJejumPct: { min: 0, max: 15, nome: 'Quebra de jejum' },
} as const;

export const BovinoculturaSettingsTab: React.FC<{
  activeTab: string;
  triggerSave: number;
  onSaveStatus: (saving: boolean, success: boolean) => void;
}> = ({ triggerSave, onSaveStatus }) => {
  const { activeTenantId } = useTenant();
  const queryClient = useQueryClient();
  const [loading, setLoading] = useState(true);
  const [fazendaId, setFazendaId] = useState<string | null>(null);

  const [formData, setFormData] = useState({
    rendimentoCarcaca: RENDIMENTO_CARCACA_PADRAO,
    pesoBoiGordo: 500,
    idadeBoiGordo: 36,
    pesoVaca: 450,
    idadeVaca: 36,
    custoFormacaoBezerro: 0,
    diasMinimosPosParto: 30,
    idadeMinimaCoberturaMeses: 14,
    pesoMinimoCoberturaKg: 0,
    eccMinimoProtocolo: 0,
    relacaoTouroVaca: 30,
    diasMinDiagnosticoUltrassom: 28,
    diasMinDiagnosticoPalpacao: 45,
    diasAdaptacao: 15,
    pctTerminacao: 90,
    diasAlertaPartoProximo: 15,
    diasAlertaDiagnosticoPendente: 30,
    diasAlertaVaziaSemCobertura: 21,
    diasAlertaPosPartoSemCobertura: 60,
    mesSecaInicio: 4,
    mesSecaFim: 9,
    capacidadeSecaPct: 60,
    carenciaAdubacaoDias: 3,
    custoArrobaSemPerdas: 0,
    rateioDespesasUA: 0,
    diariaOperacionalConfinamento: 0,
    custoFixoCabDia: 0,
    taxaDescontoPrazoMes: 1,
    despesaVendaPct: 1.5,
    frotaChecklistBloqueia: 1,
    vendaVivaCarenciaBloqueia: 0,
    frotaBloqueiaCnhVencida: 0,
    frotaKmDiaMax: 1200,
    cochoAumentoPct: AJUSTE_COCHO_PADRAO.aumentoPct,
    cochoReducaoLevePct: AJUSTE_COCHO_PADRAO.reducaoLevePct,
    cochoReducaoAltaPct: AJUSTE_COCHO_PADRAO.reducaoAltaPct,
    gmdJanelaDias: 120,
    gmdIntervaloMinimoDias: 21,
    quebraJejumPct: QUEBRA_JEJUM_PCT_PADRAO,
  });

  const fetchSettings = async () => {
    if (!activeTenantId) {
      return;
    }
    setLoading(true);
    try {
      // Primeira fazenda do tenant (ordem determinística: a MESMA que useParametrosPecuaria lê;
      // sem ORDER BY o .limit(1) podia pegar outra fazenda e salvar onde ninguém lê).
      const { data, error } = await supabase
        .from('fazendas')
        .select('id, configuracoes')
        .eq('tenant_id', activeTenantId)
        .order('created_at', { ascending: true })
        .order('id', { ascending: true })
        .limit(1)
        .maybeSingle();

      if (error) {
        throw error;
      }

      if (data) {
        setFazendaId(data.id);
        const configBovinocultura = data.configuracoes?.pecuaria || {};
        setFormData({
          rendimentoCarcaca: configBovinocultura.rendimentoCarcaca ?? RENDIMENTO_CARCACA_PADRAO,
          pesoBoiGordo: configBovinocultura.pesoBoiGordo ?? 500,
          idadeBoiGordo: configBovinocultura.idadeBoiGordo ?? 36,
          pesoVaca: configBovinocultura.pesoVaca ?? 450,
          idadeVaca: configBovinocultura.idadeVaca ?? 36,
          custoFormacaoBezerro: configBovinocultura.custoFormacaoBezerro ?? 0,
          diasMinimosPosParto: configBovinocultura.diasMinimosPosParto ?? 30,
          idadeMinimaCoberturaMeses: configBovinocultura.idadeMinimaCoberturaMeses ?? 14,
          pesoMinimoCoberturaKg: configBovinocultura.pesoMinimoCoberturaKg ?? 0,
          eccMinimoProtocolo: configBovinocultura.eccMinimoProtocolo ?? 0,
          relacaoTouroVaca: configBovinocultura.relacaoTouroVaca ?? 30,
          diasMinDiagnosticoUltrassom: configBovinocultura.diasMinDiagnosticoUltrassom ?? 28,
          diasMinDiagnosticoPalpacao: configBovinocultura.diasMinDiagnosticoPalpacao ?? 45,
          diasAdaptacao: configBovinocultura.diasAdaptacao ?? 15,
          pctTerminacao: configBovinocultura.pctTerminacao ?? 90,
          diasAlertaPartoProximo: configBovinocultura.diasAlertaPartoProximo ?? 15,
          diasAlertaDiagnosticoPendente: configBovinocultura.diasAlertaDiagnosticoPendente ?? 30,
          diasAlertaVaziaSemCobertura: configBovinocultura.diasAlertaVaziaSemCobertura ?? 21,
          diasAlertaPosPartoSemCobertura: configBovinocultura.diasAlertaPosPartoSemCobertura ?? 60,
          mesSecaInicio: configBovinocultura.mesSecaInicio ?? 4,
          mesSecaFim: configBovinocultura.mesSecaFim ?? 9,
          capacidadeSecaPct: configBovinocultura.capacidadeSecaPct ?? 60,
          carenciaAdubacaoDias: configBovinocultura.carenciaAdubacaoDias ?? 3,
          custoArrobaSemPerdas: configBovinocultura.custoArrobaSemPerdas ?? 0,
          rateioDespesasUA: configBovinocultura.rateioDespesasUA ?? 0,
          diariaOperacionalConfinamento: configBovinocultura.diariaOperacionalConfinamento ?? 0,
          custoFixoCabDia: configBovinocultura.custoFixoCabDia ?? 0,
          taxaDescontoPrazoMes: configBovinocultura.taxaDescontoPrazoMes ?? 1,
          despesaVendaPct: configBovinocultura.despesaVendaPct ?? 1.5,
          frotaChecklistBloqueia: configBovinocultura.frotaChecklistBloqueia ?? 1,
          vendaVivaCarenciaBloqueia: configBovinocultura.vendaVivaCarenciaBloqueia ?? 0,
          frotaBloqueiaCnhVencida: configBovinocultura.frotaBloqueiaCnhVencida ?? 0,
          frotaKmDiaMax: configBovinocultura.frotaKmDiaMax ?? 1200,
          cochoAumentoPct: configBovinocultura.cochoAumentoPct ?? AJUSTE_COCHO_PADRAO.aumentoPct,
          cochoReducaoLevePct:
            configBovinocultura.cochoReducaoLevePct ?? AJUSTE_COCHO_PADRAO.reducaoLevePct,
          cochoReducaoAltaPct:
            configBovinocultura.cochoReducaoAltaPct ?? AJUSTE_COCHO_PADRAO.reducaoAltaPct,
          gmdJanelaDias: configBovinocultura.gmdJanelaDias ?? 120,
          gmdIntervaloMinimoDias: configBovinocultura.gmdIntervaloMinimoDias ?? 21,
          quebraJejumPct: configBovinocultura.quebraJejumPct ?? QUEBRA_JEJUM_PCT_PADRAO,
        });
      }
    } catch (error) {
      console.error('Erro ao buscar configurações:', error);
      toast.error('Não foi possível carregar os parâmetros. Os valores exibidos são os padrões.');
    } finally {
      setLoading(false);
    }
  };

  const handleSave = async () => {
    if (!fazendaId) {
      toast.error('Nenhuma fazenda encontrada para este tenant.');
      return;
    }
    for (const [chave, lim] of Object.entries(LIMITES)) {
      const v = (formData as Record<string, number>)[chave];
      if (!Number.isFinite(v) || v < lim.min || v > lim.max) {
        toast.error(`${lim.nome}: informe um valor entre ${lim.min} e ${lim.max}.`);
        return;
      }
    }
    onSaveStatus(true, false);

    try {
      // Lê as configurações ATUAIS e mescla (não substitui): quebra de embarque, faixas de
      // conversão alimentar e gestação por raça ficam em configuracoes.pecuaria e eram apagadas
      // a cada salvamento desta tela.
      const { data: currentData, error: readError } = await supabase
        .from('fazendas')
        .select('configuracoes')
        .eq('tenant_id', activeTenantId)
        .eq('id', fazendaId)
        .single();
      if (readError) {
        throw readError;
      }

      const newConfig = {
        ...(currentData?.configuracoes || {}),
        pecuaria: {
          ...((currentData?.configuracoes as any)?.pecuaria || {}),
          ...formData,
        },
      };

      const { error } = await supabase
        .from('fazendas')
        .update({ configuracoes: newConfig })
        .eq('id', fazendaId)
        .eq('tenant_id', activeTenantId);

      if (error) {
        throw error;
      }

      queryClient.invalidateQueries({ queryKey: ['parametros_pecuaria'] });
      toast.success('Parâmetros zootécnicos atualizados com sucesso!');
      onSaveStatus(false, true);
      setTimeout(() => onSaveStatus(false, false), 3000);
    } catch (error) {
      console.error('Erro ao salvar configurações:', error);
      toast.error('Erro ao salvar os parâmetros.');
      onSaveStatus(false, false);
    }
  };

  useEffect(() => {
    queueMicrotask(() => {
      fetchSettings();
    });
  }, [activeTenantId]);

  // O contador do botão é compartilhado entre as abas: só salva quando ele MUDA depois que a aba
  // montou (antes, entrar na aba com o contador já > 0 disparava um salvamento sozinho).
  const triggerInicialRef = useRef(triggerSave);
  useEffect(() => {
    if (triggerSave !== triggerInicialRef.current) {
      triggerInicialRef.current = triggerSave;
      handleSave();
    }
  }, [triggerSave]);

  if (loading) {
    return (
      <div className="hub-content" style={{ padding: '24px', opacity: 0.5 }}>
        Carregando parâmetros...
      </div>
    );
  }

  return (
    <div
      className="hub-content animate-fade-in"
      style={{ padding: '24px', display: 'flex', flexDirection: 'column', gap: '24px' }}
    >
      <div
        style={{
          display: 'flex',
          gap: '12px',
          padding: '14px 16px',
          background: 'hsl(var(--bg-card))',
          border: '1px solid hsl(var(--border))',
          borderRadius: '8px',
          color: 'hsl(var(--text-muted))',
        }}
      >
        <Info size={18} style={{ flexShrink: 0, marginTop: '2px' }} />
        <p style={{ margin: 0, fontSize: '13px', lineHeight: 1.5 }}>
          O rendimento de carcaça vale para os <strong>novos</strong> cálculos de arrobas produzidas
          (check-out do confinamento e simulações); ciclos já encerrados mantêm os valores gravados.
          Os limites de peso e idade abaixo ficam guardados na fazenda, mas a classificação
          automática de categoria ainda usa os limites padrão do sistema.
        </p>
      </div>

      <div
        style={{
          display: 'grid',
          gridTemplateColumns: 'repeat(auto-fit, minmax(300px, 1fr))',
          gap: '24px',
        }}
      >
        {/* Rendimento */}
        <div
          style={{
            background: 'var(--bg-card)',
            padding: '20px',
            borderRadius: '12px',
            border: '1px solid var(--border)',
          }}
        >
          <h3
            style={{
              fontSize: '15px',
              fontWeight: 600,
              marginBottom: '16px',
              color: 'var(--text-main)',
            }}
          >
            Rendimento de Carcaça
          </h3>
          <div className="tauze-input-group">
            <label className="tauze-label">Rendimento Padrão (%)</label>
            <input
              type="number"
              className="tauze-input"
              value={formData.rendimentoCarcaca}
              onChange={(e) =>
                setFormData({ ...formData, rendimentoCarcaca: Number(e.target.value) })
              }
              min={LIMITES.rendimentoCarcaca.min}
              max={LIMITES.rendimentoCarcaca.max}
              step={0.1}
            />
            <span
              style={{
                fontSize: '12px',
                color: 'var(--text-muted)',
                marginTop: '4px',
                display: 'block',
              }}
            >
              Utilizado para converter Kg Vivo em Arroba Produzida. (Padrão do sistema: 52%; faixa
              aceita: 40 a 65%)
            </span>
          </div>
          <div className="tauze-input-group" style={{ marginTop: 16 }}>
            <label className="tauze-label" htmlFor="cfg-custo-bezerro">
              Custo de formação por bezerro nascido (R$)
            </label>
            <input
              id="cfg-custo-bezerro"
              type="number"
              className="tauze-input"
              min={0}
              step={1}
              value={formData.custoFormacaoBezerro}
              onChange={(e) =>
                setFormData({
                  ...formData,
                  custoFormacaoBezerro: Math.max(0, Number(e.target.value)),
                })
              }
            />
            <span
              style={{
                fontSize: '12px',
                color: 'var(--text-muted)',
                marginTop: '4px',
                display: 'block',
              }}
            >
              Custo anual da cria dividido pelos bezerros desmamados. Entra na margem do animal e do
              lote a partir da desmama; não altera a DRE nem o LCDPR. Zero = não usar.
            </span>
          </div>
        </div>

        {/* Resultado do lote (PCT-15) */}
        <div
          style={{
            background: 'var(--bg-card)',
            padding: '20px',
            borderRadius: '12px',
            border: '1px solid var(--border)',
          }}
        >
          <h3
            style={{
              fontSize: '15px',
              fontWeight: 600,
              marginBottom: '16px',
              color: 'var(--text-main)',
            }}
          >
            Resultado do Lote
          </h3>
          <div className="tauze-input-group">
            <label className="tauze-label">Número principal do custo da @ produzida</label>
            <select
              className="tauze-input"
              value={formData.custoArrobaSemPerdas}
              onChange={(e) =>
                setFormData({ ...formData, custoArrobaSemPerdas: Number(e.target.value) })
              }
            >
              <option value={0}>Com perdas por morte (padrão)</option>
              <option value={1}>Sem perdas por morte</option>
            </select>
            <span
              style={{
                fontSize: '12px',
                color: 'var(--text-muted)',
                marginTop: '4px',
                display: 'block',
              }}
            >
              Os dois números são sempre calculados e aparecem no detalhe do lote; aqui você escolhe
              qual vira o principal no painel e no Financeiro.
            </span>
          </div>
          <div className="tauze-input-group" style={{ marginTop: '16px' }}>
            <label className="tauze-label">Como dividir as despesas entre os animais</label>
            <select
              className="tauze-input"
              value={formData.rateioDespesasUA}
              onChange={(e) =>
                setFormData({ ...formData, rateioDespesasUA: Number(e.target.value) })
              }
            >
              <option value={0}>Por cabeça e dias no lote (padrão)</option>
              <option value={1}>Por peso e dias no lote (UA de 450 kg)</option>
            </select>
            <span
              style={{
                fontSize: '12px',
                color: 'var(--text-muted)',
                marginTop: '4px',
                display: 'block',
              }}
            >
              Vale para salário, energia, arrendamento e outras contas com lote, ou de categoria
              marcada para dividir no rebanho (Financeiro &gt; Categorias Financeiras, aqui em
              Configurações).
            </span>
          </div>
          <div className="tauze-input-group" style={{ marginTop: '16px' }}>
            <label className="tauze-label">Diária operacional do confinamento (R$/cab/dia)</label>
            <input
              type="number"
              className="tauze-input"
              value={formData.diariaOperacionalConfinamento}
              onChange={(e) =>
                setFormData({ ...formData, diariaOperacionalConfinamento: Number(e.target.value) })
              }
              min={LIMITES.diariaOperacionalConfinamento.min}
              max={LIMITES.diariaOperacionalConfinamento.max}
              step={0.1}
            />
            <span
              style={{
                fontSize: '12px',
                color: 'var(--text-muted)',
                marginTop: '4px',
                display: 'block',
              }}
            >
              Mão de obra, depreciação e demais custos fixos do curral. Entra no custo do ciclo ao
              encerrar. Se a folha já é dividida entre os lotes no Financeiro, não some aqui de
              novo. 0 = não informado.
            </span>
          </div>
          <div className="tauze-input-group" style={{ marginTop: '16px' }}>
            <label className="tauze-label">Custo fixo por cabeça/dia (R$)</label>
            <input
              type="number"
              className="tauze-input"
              value={formData.custoFixoCabDia}
              onChange={(e) =>
                setFormData({ ...formData, custoFixoCabDia: Number(e.target.value) })
              }
              min={LIMITES.custoFixoCabDia.min}
              max={LIMITES.custoFixoCabDia.max}
              step={0.1}
            />
            <span
              style={{
                fontSize: '12px',
                color: 'var(--text-muted)',
                marginTop: '4px',
                display: 'block',
              }}
            >
              Mão de obra, arrendamento e depreciação por cabeça ao dia. Entra no custo da @
              produzida e na margem do lote e do painel. 0 = não informado. Se a folha já é dividida
              entre os lotes no Financeiro, não some aqui de novo.
            </span>
          </div>
        </div>

        {/* Mercado: ofertas a prazo (PCT-36, MER-11) */}
        <div
          style={{
            background: 'var(--bg-card)',
            padding: '20px',
            borderRadius: '12px',
            border: '1px solid var(--border)',
          }}
        >
          <div className="tauze-input-group">
            <label className="tauze-label">Taxa para oferta a prazo (% ao mês)</label>
            <input
              type="number"
              className="tauze-input"
              value={formData.taxaDescontoPrazoMes}
              onChange={(e) =>
                setFormData({ ...formData, taxaDescontoPrazoMes: Number(e.target.value) })
              }
              min={LIMITES.taxaDescontoPrazoMes.min}
              max={LIMITES.taxaDescontoPrazoMes.max}
              step={0.1}
            />
            <span
              style={{
                fontSize: '12px',
                color: 'var(--text-muted)',
                marginTop: '4px',
                display: 'block',
              }}
            >
              Traz o preço de uma oferta com prazo para o valor à vista, na comparação das ofertas e
              no preço da praça. Padrão 1% ao mês.
            </span>
          </div>
          <div className="tauze-input-group" style={{ marginTop: '16px' }}>
            <label className="tauze-label">Despesa de venda (% do preço da @)</label>
            <input
              type="number"
              className="tauze-input"
              value={formData.despesaVendaPct}
              onChange={(e) =>
                setFormData({ ...formData, despesaVendaPct: Number(e.target.value) })
              }
              min={LIMITES.despesaVendaPct.min}
              max={LIMITES.despesaVendaPct.max}
              step={0.1}
            />
            <span
              style={{
                fontSize: '12px',
                color: 'var(--text-muted)',
                marginTop: '4px',
                display: 'block',
              }}
            >
              Contribuição sobre a comercialização, comissão e outras despesas que saem do preço da
              @ na venda. Entra no ponto de equilíbrio do Mercado. Padrão 1,5%; confirme o valor com
              o seu contador.
            </span>
          </div>
        </div>

        {/* Venda de animal vivo em carência (PCT-18, VIVO-07) */}
        <div
          style={{
            background: 'var(--bg-card)',
            padding: '20px',
            borderRadius: '12px',
            border: '1px solid var(--border)',
          }}
        >
          <div className="tauze-input-group">
            <label className="tauze-label" htmlFor="cfg-venda-viva-carencia">
              Venda de animal vivo em carência de abate
            </label>
            <select
              id="cfg-venda-viva-carencia"
              className="tauze-input"
              value={formData.vendaVivaCarenciaBloqueia >= 1 ? 1 : 0}
              onChange={(e) =>
                setFormData({ ...formData, vendaVivaCarenciaBloqueia: Number(e.target.value) })
              }
            >
              <option value={0}>Avisar e registrar (padrão)</option>
              <option value={1}>Bloquear</option>
            </select>
            <span
              style={{
                fontSize: '12px',
                color: 'var(--text-muted)',
                marginTop: '4px',
                display: 'block',
              }}
            >
              A carência de abate impede o abate, não a venda de animal vivo para recria ou engorda.
              Em "avisar", o romaneio de venda pede confirmação e grava a lista de animais em
              carência com a data de liberação (sai no PDF). O abate continua sempre bloqueado.
            </span>
          </div>
        </div>

        {/* Frota: checklist reprovado (PCT-36b) */}
        <div
          style={{
            background: 'var(--bg-card)',
            padding: '20px',
            borderRadius: '12px',
            border: '1px solid var(--border)',
          }}
        >
          <div className="tauze-input-group">
            <label className="tauze-label">Checklist reprovado bloqueia a máquina</label>
            <select
              className="tauze-input"
              value={formData.frotaChecklistBloqueia >= 1 ? 1 : 0}
              onChange={(e) =>
                setFormData({ ...formData, frotaChecklistBloqueia: Number(e.target.value) })
              }
            >
              <option value={1}>Sim: item crítico reprovado deixa a máquina Quebrada</option>
              <option value={0}>Não: só abre a ordem de serviço</option>
            </select>
            <span
              style={{
                fontSize: '12px',
                color: 'var(--text-muted)',
                marginTop: '4px',
                display: 'block',
              }}
            >
              A máquina volta a Operacional quando a ordem de serviço é concluída, ou quando alguém
              a libera na tela da máquina informando o motivo.
            </span>
          </div>
        </div>

        {/* Frota: CNH vencida (PCT-36c, FRO-18) */}
        <div
          style={{
            background: 'var(--bg-card)',
            padding: '20px',
            borderRadius: '12px',
            border: '1px solid var(--border)',
          }}
        >
          <div className="tauze-input-group">
            <label className="tauze-label">CNH vencida bloqueia o lançamento</label>
            <select
              className="tauze-input"
              value={formData.frotaBloqueiaCnhVencida >= 1 ? 1 : 0}
              onChange={(e) =>
                setFormData({ ...formData, frotaBloqueiaCnhVencida: Number(e.target.value) })
              }
            >
              <option value={0}>Não: só avisa</option>
              <option value={1}>
                Sim: frete e apontamento de veículo recusam operador com CNH vencida
              </option>
            </select>
            <span
              style={{
                fontSize: '12px',
                color: 'var(--text-muted)',
                marginTop: '4px',
                display: 'block',
              }}
            >
              Vale para o operador cadastrado na Frota com a validade da CNH informada.
            </span>
          </div>
        </div>

        {/* Frota: leitura do hodômetro fora do possível (Lote 9, FRO-02) */}
        <div
          style={{
            background: 'var(--bg-card)',
            padding: '20px',
            borderRadius: '12px',
            border: '1px solid var(--border)',
          }}
        >
          <div className="tauze-input-group">
            <label className="tauze-label">Máximo que um veículo roda por dia (km)</label>
            <CampoNumero
              casas={0}
              min={100}
              max={5000}
              value={formData.frotaKmDiaMax}
              onChange={(e) => setFormData({ ...formData, frotaKmDiaMax: Number(e.target.value) })}
            />
            <span
              style={{
                fontSize: '12px',
                color: 'var(--text-muted)',
                marginTop: '4px',
                display: 'block',
              }}
            >
              Leitura de hodômetro acima disso, contando os dias desde a última, só entra com
              motivo. Para horímetro o limite é de 24 horas por dia.
            </span>
          </div>
        </div>

        {/* Leitura de cocho (PCT-23) */}
        <div
          style={{
            background: 'var(--bg-card)',
            padding: '20px',
            borderRadius: '12px',
            border: '1px solid var(--border)',
          }}
        >
          <h3
            style={{
              fontSize: '15px',
              fontWeight: 600,
              marginBottom: '16px',
              color: 'var(--text-main)',
            }}
          >
            Leitura de cocho
          </h3>
          <div className="tauze-input-group">
            <label className="tauze-label">Cocho limpo: aumentar o próximo trato em (%)</label>
            <input
              type="number"
              className="tauze-input"
              value={formData.cochoAumentoPct}
              onChange={(e) =>
                setFormData({ ...formData, cochoAumentoPct: Number(e.target.value) })
              }
              min={LIMITES.cochoAumentoPct.min}
              max={LIMITES.cochoAumentoPct.max}
              step={0.5}
            />
            <span
              style={{
                fontSize: '12px',
                color: 'var(--text-muted)',
                marginTop: '4px',
                display: 'block',
              }}
            >
              Notas −1 e 0 na leitura de cocho. Nota 1 mantém o trato. (Padrão: 5%)
            </span>
          </div>
          <div className="tauze-input-group" style={{ marginTop: '16px' }}>
            <label className="tauze-label">Sobra moderada: reduzir o próximo trato em (%)</label>
            <input
              type="number"
              className="tauze-input"
              value={formData.cochoReducaoLevePct}
              onChange={(e) =>
                setFormData({ ...formData, cochoReducaoLevePct: Number(e.target.value) })
              }
              min={LIMITES.cochoReducaoLevePct.min}
              max={LIMITES.cochoReducaoLevePct.max}
              step={0.5}
            />
            <span
              style={{
                fontSize: '12px',
                color: 'var(--text-muted)',
                marginTop: '4px',
                display: 'block',
              }}
            >
              Nota 2 na leitura de cocho. (Padrão: 5%)
            </span>
          </div>
          <div className="tauze-input-group" style={{ marginTop: '16px' }}>
            <label className="tauze-label">Muita sobra: reduzir o próximo trato em (%)</label>
            <input
              type="number"
              className="tauze-input"
              value={formData.cochoReducaoAltaPct}
              onChange={(e) =>
                setFormData({ ...formData, cochoReducaoAltaPct: Number(e.target.value) })
              }
              min={LIMITES.cochoReducaoAltaPct.min}
              max={LIMITES.cochoReducaoAltaPct.max}
              step={0.5}
            />
            <span
              style={{
                fontSize: '12px',
                color: 'var(--text-muted)',
                marginTop: '4px',
                display: 'block',
              }}
            >
              Notas 3 e 4 na leitura de cocho. (Padrão: 10%)
            </span>
          </div>
        </div>

        {/* GMD */}
        <div
          style={{
            background: 'var(--bg-card)',
            padding: '20px',
            borderRadius: '12px',
            border: '1px solid var(--border)',
          }}
        >
          <h3
            style={{
              fontSize: '15px',
              fontWeight: 600,
              marginBottom: '16px',
              color: 'var(--text-main)',
            }}
          >
            Ganho médio diário (GMD)
          </h3>
          <div
            className="form-grid-2"
            style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '16px' }}
          >
            <div className="tauze-input-group">
              <label className="tauze-label">Janela do GMD (dias)</label>
              <input
                type="number"
                className="tauze-input"
                value={formData.gmdJanelaDias}
                onChange={(e) =>
                  setFormData({ ...formData, gmdJanelaDias: Number(e.target.value) })
                }
                min={LIMITES.gmdJanelaDias.min}
                max={LIMITES.gmdJanelaDias.max}
              />
            </div>
            <div className="tauze-input-group">
              <label className="tauze-label">Intervalo mínimo entre pesagens (dias)</label>
              <input
                type="number"
                className="tauze-input"
                value={formData.gmdIntervaloMinimoDias}
                onChange={(e) =>
                  setFormData({ ...formData, gmdIntervaloMinimoDias: Number(e.target.value) })
                }
                min={LIMITES.gmdIntervaloMinimoDias.min}
                max={LIMITES.gmdIntervaloMinimoDias.max}
              />
            </div>
            <div className="tauze-input-group">
              <label className="tauze-label" htmlFor="cfg-quebra-jejum">
                Quebra de jejum (%)
              </label>
              <input
                id="cfg-quebra-jejum"
                type="number"
                step="0.5"
                className="tauze-input"
                value={formData.quebraJejumPct}
                onChange={(e) =>
                  setFormData({ ...formData, quebraJejumPct: Number(e.target.value) })
                }
                min={LIMITES.quebraJejumPct.min}
                max={LIMITES.quebraJejumPct.max}
              />
            </div>
          </div>
          <span
            style={{
              fontSize: '12px',
              color: 'var(--text-muted)',
              marginTop: '8px',
              display: 'block',
            }}
          >
            Uma só conta para Animais, Lotes, Pesagem, Painel e dossiê: ganho entre a pesagem mais
            recente e uma anterior com pelo menos o intervalo mínimo de diferença, dentro da janela.
            Pesagens muito próximas medem enchimento do trato digestivo, não ganho. (Padrão: 120 e
            21 dias) Quando um par de pesagens mistura peso cheio e peso em jejum, o peso cheio é
            convertido para o equivalente em jejum com a quebra acima (padrão 4%) e o GMD aparece
            como "ajustado".
          </span>
        </div>

        {/* Machos */}
        <div
          style={{
            background: 'var(--bg-card)',
            padding: '20px',
            borderRadius: '12px',
            border: '1px solid var(--border)',
          }}
        >
          <h3
            style={{
              fontSize: '15px',
              fontWeight: 600,
              marginBottom: '16px',
              color: 'var(--text-main)',
            }}
          >
            Limites para Machos
          </h3>
          <div
            className="form-grid-2"
            style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '16px' }}
          >
            <div className="tauze-input-group">
              <label className="tauze-label">Peso Boi Gordo (Kg)</label>
              <input
                type="number"
                className="tauze-input"
                value={formData.pesoBoiGordo}
                onChange={(e) => setFormData({ ...formData, pesoBoiGordo: Number(e.target.value) })}
              />
            </div>
          </div>
          <span
            style={{
              fontSize: '12px',
              color: 'var(--text-muted)',
              marginTop: '8px',
              display: 'block',
            }}
          >
            Macho acima deste peso (e com mais de 12 meses) é classificado automaticamente como "Boi
            Gordo". Touros inteiros de reprodução continuam como "Touro".
          </span>
        </div>

        {/* Fêmeas */}
        <div
          style={{
            background: 'var(--bg-card)',
            padding: '20px',
            borderRadius: '12px',
            border: '1px solid var(--border)',
          }}
        >
          <h3
            style={{
              fontSize: '15px',
              fontWeight: 600,
              marginBottom: '16px',
              color: 'var(--text-main)',
            }}
          >
            Limites para Fêmeas
          </h3>
          <div
            className="form-grid-2"
            style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '16px' }}
          >
            <div className="tauze-input-group">
              <label className="tauze-label">Idade (Meses)</label>
              <input
                type="number"
                className="tauze-input"
                value={formData.idadeVaca}
                onChange={(e) => setFormData({ ...formData, idadeVaca: Number(e.target.value) })}
              />
            </div>
          </div>
          <span
            style={{
              fontSize: '12px',
              color: 'var(--text-muted)',
              marginTop: '8px',
              display: 'block',
            }}
          >
            Fêmea que já pariu, ou acima da idade informada, é classificada automaticamente como
            "Vaca". O peso não classifica mais fêmea (uma novilha pesada continua novilha).
          </span>
        </div>

        <div
          style={{
            gridColumn: '1 / -1',
            background: 'var(--bg-card)',
            padding: '20px',
            borderRadius: '12px',
            border: '1px solid var(--border)',
          }}
        >
          <h3
            style={{
              fontSize: '15px',
              fontWeight: 600,
              marginBottom: '16px',
              color: 'var(--text-main)',
            }}
          >
            Aptidão para cobertura (IATF e monta)
          </h3>
          <div
            className="form-grid-2"
            style={{
              display: 'grid',
              gridTemplateColumns: 'repeat(auto-fit, minmax(180px, 1fr))',
              gap: '16px',
            }}
          >
            <div className="tauze-input-group">
              <label className="tauze-label" htmlFor="cfg-pos-parto">
                Dias mínimos pós-parto
              </label>
              <input
                id="cfg-pos-parto"
                type="number"
                min={0}
                max={120}
                className="tauze-input"
                value={formData.diasMinimosPosParto}
                onChange={(e) =>
                  setFormData({ ...formData, diasMinimosPosParto: Number(e.target.value) })
                }
              />
            </div>
            <div className="tauze-input-group">
              <label className="tauze-label" htmlFor="cfg-idade-cobertura">
                Idade mínima da novilha (meses)
              </label>
              <input
                id="cfg-idade-cobertura"
                type="number"
                min={0}
                max={48}
                className="tauze-input"
                value={formData.idadeMinimaCoberturaMeses}
                onChange={(e) =>
                  setFormData({ ...formData, idadeMinimaCoberturaMeses: Number(e.target.value) })
                }
              />
            </div>
            <div className="tauze-input-group">
              <label className="tauze-label" htmlFor="cfg-peso-cobertura">
                Peso mínimo (kg)
              </label>
              <input
                id="cfg-peso-cobertura"
                type="number"
                min={0}
                max={700}
                className="tauze-input"
                value={formData.pesoMinimoCoberturaKg}
                onChange={(e) =>
                  setFormData({ ...formData, pesoMinimoCoberturaKg: Number(e.target.value) })
                }
              />
            </div>
            <div className="tauze-input-group">
              <label className="tauze-label" htmlFor="cfg-ecc-protocolo">
                ECC mínimo para protocolo (0 = desligado)
              </label>
              <input
                id="cfg-ecc-protocolo"
                type="number"
                min={0}
                max={5}
                step={0.25}
                className="tauze-input"
                value={formData.eccMinimoProtocolo}
                onChange={(e) =>
                  setFormData({ ...formData, eccMinimoProtocolo: Number(e.target.value) })
                }
              />
            </div>
            {(
              [
                ['diasMinDiagnosticoUltrassom', 'Ultrassom: mínimo de dias após cobrir'],
                ['diasMinDiagnosticoPalpacao', 'Palpação: mínimo de dias após cobrir'],
                ['diasAdaptacao', 'Confinamento: dias de adaptação'],
                ['pctTerminacao', 'Confinamento: terminação a partir de (% do ciclo)'],
                ['diasAlertaPartoProximo', 'Avisar parto próximo (dias antes)'],
                ['diasAlertaDiagnosticoPendente', 'Avisar diagnóstico pendente (dias após cobrir)'],
                ['diasAlertaVaziaSemCobertura', 'Avisar vazia sem cobertura (dias)'],
                ['diasAlertaPosPartoSemCobertura', 'Avisar pós-parto sem cobertura (dias)'],
              ] as const
            ).map(([chave, rotulo]) => (
              <div className="tauze-input-group" key={chave}>
                <label className="tauze-label" htmlFor={`cfg-${chave}`}>
                  {rotulo}
                </label>
                <input
                  id={`cfg-${chave}`}
                  type="number"
                  min={LIMITES[chave].min}
                  max={LIMITES[chave].max}
                  className="tauze-input"
                  value={formData[chave]}
                  onChange={(e) => setFormData({ ...formData, [chave]: Number(e.target.value) })}
                />
              </div>
            ))}
            <div className="tauze-input-group">
              <label className="tauze-label" htmlFor="cfg-touro-vaca">
                Fêmeas por touro (máximo)
              </label>
              <input
                id="cfg-touro-vaca"
                type="number"
                min={5}
                max={100}
                className="tauze-input"
                value={formData.relacaoTouroVaca}
                onChange={(e) =>
                  setFormData({ ...formData, relacaoTouroVaca: Number(e.target.value) })
                }
              />
            </div>
          </div>
          <span
            style={{
              fontSize: '12px',
              color: 'var(--text-muted)',
              marginTop: '8px',
              display: 'block',
            }}
          >
            Fêmea prenha nunca entra em protocolo nem recebe nova cobertura. Além disso, o sistema
            recusa a recém-parida e a novilha abaixo destes mínimos. Use 0 para desligar uma regra
            (o peso mínimo vem desligado: em geral 60 a 65% do peso adulto da raça). Acima do máximo
            de fêmeas por touro a estação de monta só avisa.
          </span>
        </div>

        <div
          style={{
            gridColumn: '1 / -1',
            background: 'var(--bg-card)',
            padding: '20px',
            borderRadius: '12px',
            border: '1px solid var(--border)',
          }}
        >
          <h3
            style={{
              fontSize: '15px',
              fontWeight: 600,
              marginBottom: '16px',
              color: 'var(--text-main)',
            }}
          >
            Seca e capacidade dos pastos
          </h3>
          <div
            className="form-grid-2"
            style={{
              display: 'grid',
              gridTemplateColumns: 'repeat(auto-fit, minmax(180px, 1fr))',
              gap: '16px',
            }}
          >
            <div className="tauze-input-group">
              <label className="tauze-label" htmlFor="cfg-seca-inicio">
                Mês de início da seca (1–12)
              </label>
              <input
                id="cfg-seca-inicio"
                type="number"
                min={1}
                max={12}
                className="tauze-input"
                value={formData.mesSecaInicio}
                onChange={(e) =>
                  setFormData({ ...formData, mesSecaInicio: Number(e.target.value) })
                }
              />
            </div>
            <div className="tauze-input-group">
              <label className="tauze-label" htmlFor="cfg-seca-fim">
                Mês de fim da seca (1–12)
              </label>
              <input
                id="cfg-seca-fim"
                type="number"
                min={1}
                max={12}
                className="tauze-input"
                value={formData.mesSecaFim}
                onChange={(e) => setFormData({ ...formData, mesSecaFim: Number(e.target.value) })}
              />
            </div>
            <div className="tauze-input-group">
              <label className="tauze-label" htmlFor="cfg-seca-pct">
                Capacidade na seca (% das águas)
              </label>
              <input
                id="cfg-seca-pct"
                type="number"
                min={20}
                max={100}
                className="tauze-input"
                value={formData.capacidadeSecaPct}
                onChange={(e) =>
                  setFormData({ ...formData, capacidadeSecaPct: Number(e.target.value) })
                }
              />
            </div>
            <div className="tauze-input-group">
              <label className="tauze-label" htmlFor="cfg-carencia-adubo">
                Carência após adubar (dias)
              </label>
              <input
                id="cfg-carencia-adubo"
                type="number"
                min={0}
                max={180}
                className="tauze-input"
                value={formData.carenciaAdubacaoDias}
                onChange={(e) =>
                  setFormData({ ...formData, carenciaAdubacaoDias: Number(e.target.value) })
                }
              />
            </div>
          </div>
          <span
            style={{
              fontSize: '12px',
              color: 'var(--text-muted)',
              marginTop: '8px',
              display: 'block',
            }}
          >
            Nos meses de seca, a lotação dos pastos, o selo de pressão e os alertas usam a
            capacidade das águas multiplicada por este percentual. Padrão: abril a setembro, 60%. Se
            a seca atravessar o ano (ex.: novembro a fevereiro), informe início 11 e fim 2.
          </span>
        </div>
      </div>
    </div>
  );
};

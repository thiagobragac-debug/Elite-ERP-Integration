import React, { useEffect, useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { Save, Scale } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { usePermissions } from '../../hooks/usePermissions';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';
import { CONFIG_FISCAL_PADRAO, useConfigFiscal } from '../../hooks/useConfigFiscal';

type Form = Record<string, any>;

const NUMERICOS = [
  'funrural_aliquota_compra',
  'rat_aliquota_compra',
  'senar_aliquota_compra',
  'funrural_aliquota_venda',
] as const;

const Campo: React.FC<{ rotulo: string; ajuda?: string; children: React.ReactNode }> = ({
  rotulo,
  ajuda,
  children,
}) => (
  <div className="tauze-field-group">
    <div className="tauze-label">{rotulo}</div>
    {children}
    {ajuda && <div style={{ fontSize: 12, opacity: 0.7, marginTop: 4 }}>{ajuda}</div>}
  </div>
);

/** Parâmetros fiscais de cada empresa. O sistema não traz percentuais fixos: quem informa é a empresa/contador. */
export const FiscalSettings: React.FC = () => {
  const { activeTenantId } = useTenant();
  const { can } = usePermissions();
  const queryClient = useQueryClient();
  const { config, informada, isLoading } = useConfigFiscal();
  const podeEditar = can('admin_config', 'write');
  const [form, setForm] = useState<Form>({ ...CONFIG_FISCAL_PADRAO });
  const [salvando, setSalvando] = useState(false);

  // categorias financeiras de despesa, para os padrões das compras e dos tributos retidos (PCT-16)
  const { data: categoriasDespesa = [] } = useQuery({
    queryKey: ['categorias-despesa-fiscal', activeTenantId],
    enabled: !!activeTenantId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('categorias_sistema')
        .select('id, nome, tipo_financeiro')
        .eq('tenant_id', activeTenantId!)
        .eq('modulo', 'financeiro')
        .eq('is_active', true)
        .order('nome');
      if (error) {
        throw error;
      }
      return (
        (data || []) as { id: string; nome: string; tipo_financeiro: string | null }[]
      ).filter((c) => c.tipo_financeiro !== 'RECEITA');
    },
  });
  // as colunas só existem depois da migration 20270403100000
  const temCategoriasPadrao = !!config && 'compras_categoria_padrao_id' in config;

  useEffect(() => {
    if (config) {
      queueMicrotask(() =>
        setForm(
          Object.fromEntries(
            Object.entries(config).map(([k, v]) => [
              k,
              (NUMERICOS as readonly string[]).includes(k) && v != null ? String(v) : v,
            ])
          )
        )
      );
    }
    // só recarrega quando a configuração gravada muda
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [informada, isLoading, activeTenantId]);

  const set = (k: string, v: any) => setForm((f) => ({ ...f, [k]: v }));

  const salvar = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!activeTenantId) {
      return;
    }
    const payload: Form = {
      tenant_id: activeTenantId,
      tipo_pessoa: form.tipo_pessoa || null,
      regime_tributario: form.regime_tributario || null,
      usa_lcdpr: !!form.usa_lcdpr,
      funrural_retem_compra: !!form.funrural_retem_compra,
      credita_ipi_st_compras: !!form.credita_ipi_st_compras,
      funrural_animais_retem: !!form.funrural_animais_retem,
      // só grava se a coluna já existe no banco (migration do PCT-18 aplicada)
      ...(config && 'funrural_venda_base' in config
        ? { funrural_venda_base: form.funrural_venda_base || 'BRUTO_BONIF' }
        : {}),
      ...(temCategoriasPadrao
        ? {
            compras_categoria_padrao_id: form.compras_categoria_padrao_id || null,
            tributos_retidos_categoria_id: form.tributos_retidos_categoria_id || null,
          }
        : {}),
      adiantamento_lcdpr: form.adiantamento_lcdpr,
      adiantamento_desconta_limite: !!form.adiantamento_desconta_limite,
      conta_contabil_adiant_clientes:
        String(form.conta_contabil_adiant_clientes || '').trim() || null,
      conta_contabil_adiant_fornecedores:
        String(form.conta_contabil_adiant_fornecedores || '').trim() || null,
      lcdpr_natureza_adiant_receita: String(form.lcdpr_natureza_adiant_receita || '').trim(),
      lcdpr_natureza_adiant_despesa: String(form.lcdpr_natureza_adiant_despesa || '').trim(),
      lcdpr_valor_base: form.lcdpr_valor_base,
      barter_lcdpr: form.barter_lcdpr,
      lcdpr_retencao_modo: form.lcdpr_retencao_modo || 'BRUTO_E_DESPESA',
      financiamento_lcdpr: form.financiamento_lcdpr || 'SO_JUROS',
      contador_nome: String(form.contador_nome || '').trim() || null,
      contador_email: String(form.contador_email || '').trim() || null,
      observacoes: String(form.observacoes || '').trim() || null,
    };
    for (const k of NUMERICOS) {
      const bruto = String(form[k] ?? '')
        .replace(',', '.')
        .trim();
      if (bruto === '') {
        payload[k] = null;
        continue;
      }
      const n = Number(bruto);
      if (!Number.isFinite(n) || n < 0 || n > 100) {
        toast.error('Alíquotas devem ficar entre 0 e 100.');
        return;
      }
      payload[k] = n;
    }
    if (
      !/^[0-9]{2}$/.test(payload.lcdpr_natureza_adiant_receita) ||
      !/^[0-9]{2}$/.test(payload.lcdpr_natureza_adiant_despesa)
    ) {
      toast.error('A natureza do LCDPR tem 2 dígitos (ex.: 01).');
      return;
    }
    const numAnimais = (v: any, padrao: number) => {
      const bruto = String(v ?? '')
        .replace(',', '.')
        .trim();
      return bruto === '' ? padrao : Number(bruto);
    };
    const inssAn = numAnimais(form.funrural_animais_aliq_inss, 1.3);
    const senarAn = numAnimais(form.funrural_animais_aliq_senar, 0.2);
    const diaAn = numAnimais(form.funrural_animais_dia_venc, 20);
    if (![inssAn, senarAn].every((n) => Number.isFinite(n) && n >= 0 && n <= 5)) {
      toast.error('As alíquotas de retenção na compra de gado ficam entre 0 e 5%.');
      return;
    }
    if (!Number.isInteger(diaAn) || diaAn < 1 || diaAn > 28) {
      toast.error('O dia de vencimento da retenção vai de 1 a 28.');
      return;
    }
    payload.funrural_animais_aliq_inss = inssAn;
    payload.funrural_animais_aliq_senar = senarAn;
    payload.funrural_animais_dia_venc = diaAn;
    const dias = String(form.adiantamento_alerta_dias ?? '').trim();
    if (dias === '') {
      payload.adiantamento_alerta_dias = null;
    } else {
      const n = Number(dias);
      if (!Number.isInteger(n) || n < 1 || n > 3650) {
        toast.error('O prazo de alerta deve ser um número inteiro de dias (1 a 3650).');
        return;
      }
      payload.adiantamento_alerta_dias = n;
    }
    if (payload.contador_email && !/^\S+@\S+\.\S+$/.test(payload.contador_email)) {
      toast.error('E-mail do contador inválido.');
      return;
    }
    setSalvando(true);
    const { error } = await supabase
      .from('tenant_config_fiscal')
      .upsert(payload, { onConflict: 'tenant_id' });
    setSalvando(false);
    if (error) {
      toast.error(
        error.code === '42501'
          ? 'Seu perfil não pode alterar a configuração fiscal.'
          : `Não foi possível salvar: ${error.message}`
      );
      return;
    }
    toast.success('Configuração fiscal salva.');
    queryClient.invalidateQueries({ queryKey: ['config-fiscal'] });
  };

  const dis = !podeEditar;

  return (
    <div className="animate-slide-up">
      <header className="page-header">
        <div className="header-brand-group">
          <Breadcrumb
            paths={[
              { label: 'Administração', href: '/admin/intelligence' },
              { label: 'Configuração fiscal' },
            ]}
          />
          <h1 className="page-title">Configuração fiscal</h1>
          <p className="page-subtitle">
            Informe como a sua empresa se enquadra. O sistema não assume percentuais: o que ficar em
            branco será pedido na hora do lançamento. Confirme os valores com o seu contador.
          </p>
        </div>
      </header>

      <form onSubmit={salvar} style={{ display: 'grid', gap: 16, maxWidth: 860 }}>
        <section className="glass-card" style={{ padding: 20 }}>
          <h3 style={{ marginTop: 0 }}>
            <Scale size={16} /> Perfil da empresa
          </h3>
          <div className="tauze-input-grid grid-col-2">
            <Campo rotulo="Tipo de pessoa">
              <select
                className="tauze-input"
                disabled={dis}
                value={form.tipo_pessoa || ''}
                onChange={(e) => set('tipo_pessoa', e.target.value)}
              >
                <option value="">Não informado</option>
                <option value="PF">Produtor pessoa física</option>
                <option value="PJ">Pessoa jurídica</option>
              </select>
            </Campo>
            <Campo
              rotulo="Regime tributário"
              ajuda="Para produtor PF em livro caixa, deixe não informado."
            >
              <select
                className="tauze-input"
                disabled={dis}
                value={form.regime_tributario || ''}
                onChange={(e) => set('regime_tributario', e.target.value)}
              >
                <option value="">Não informado</option>
                <option value="simples">Simples Nacional</option>
                <option value="presumido">Lucro presumido</option>
                <option value="real">Lucro real</option>
              </select>
            </Campo>
          </div>
          <label style={{ display: 'flex', gap: 8, alignItems: 'center', marginTop: 12 }}>
            <input
              type="checkbox"
              disabled={dis}
              checked={!!form.usa_lcdpr}
              onChange={(e) => set('usa_lcdpr', e.target.checked)}
            />
            Escritura o LCDPR (Livro Caixa Digital do Produtor Rural)
          </label>
          <div className="tauze-input-grid grid-col-2" style={{ marginTop: 12 }}>
            <Campo rotulo="Contador responsável">
              <input
                className="tauze-input"
                disabled={dis}
                maxLength={120}
                value={form.contador_nome || ''}
                onChange={(e) => set('contador_nome', e.target.value)}
              />
            </Campo>
            <Campo rotulo="E-mail do contador">
              <input
                className="tauze-input"
                disabled={dis}
                maxLength={120}
                value={form.contador_email || ''}
                onChange={(e) => set('contador_email', e.target.value)}
              />
            </Campo>
          </div>
        </section>

        {temCategoriasPadrao && (
          <section className="glass-card" style={{ padding: 20 }}>
            <h3 style={{ marginTop: 0 }}>Categorias das compras (Financeiro)</h3>
            <p style={{ fontSize: 12, opacity: 0.75, marginTop: 0 }}>
              Dizem em qual categoria do Financeiro cai a conta a pagar de cada nota de entrada,
              para o DRE e o LCDPR. Ordem usada: a categoria escolhida na nota, depois a ligada ao
              produto do item de maior valor, depois o padrão abaixo e, por último, a categoria
              automática do tipo do item. Notas já lançadas não mudam.
            </p>
            <div className="tauze-input-grid grid-col-2">
              <Campo
                rotulo="Categoria padrão das compras"
                ajuda="Usada quando a nota e o produto não indicam categoria. Em branco: o sistema escolhe pelo tipo do item (nutrição, sanidade, combustível, peças, serviços ou insumos)."
              >
                <select
                  className="tauze-input"
                  disabled={dis}
                  value={form.compras_categoria_padrao_id || ''}
                  onChange={(e) => set('compras_categoria_padrao_id', e.target.value)}
                >
                  <option value="">Automática, pelo tipo do item</option>
                  {categoriasDespesa.map((c) => (
                    <option key={c.id} value={c.id}>
                      {c.nome}
                    </option>
                  ))}
                </select>
              </Campo>
              <Campo
                rotulo="Categoria dos tributos retidos na nota"
                ajuda="Funrural, SENAR, ISS, IRRF e demais retenções que a empresa recolhe. Em branco: Funrural e SENAR, e Impostos e Taxas para os outros."
              >
                <select
                  className="tauze-input"
                  disabled={dis}
                  value={form.tributos_retidos_categoria_id || ''}
                  onChange={(e) => set('tributos_retidos_categoria_id', e.target.value)}
                >
                  <option value="">Automática (Funrural e SENAR / Impostos e Taxas)</option>
                  {categoriasDespesa.map((c) => (
                    <option key={c.id} value={c.id}>
                      {c.nome}
                    </option>
                  ))}
                </select>
              </Campo>
            </div>
          </section>
        )}

        <section className="glass-card" style={{ padding: 20 }}>
          <h3 style={{ marginTop: 0 }}>Funrural, RAT e SENAR</h3>
          <label style={{ display: 'flex', gap: 8, alignItems: 'center', marginBottom: 12 }}>
            <input
              type="checkbox"
              disabled={dis}
              checked={!!form.funrural_retem_compra}
              onChange={(e) => set('funrural_retem_compra', e.target.checked)}
            />
            Reter na compra de produtor rural pessoa física (só vale para empresa pessoa jurídica)
          </label>
          <label style={{ display: 'flex', gap: 8, alignItems: 'center', marginBottom: 12 }}>
            <input
              type="checkbox"
              disabled={dis}
              checked={!!form.credita_ipi_st_compras}
              onChange={(e) => set('credita_ipi_st_compras', e.target.checked)}
            />
            A empresa aproveita crédito de IPI e ICMS-ST nas compras (não somar ao custo do estoque)
          </label>
          <div
            style={{
              borderTop: '1px solid rgba(148,163,184,0.25)',
              paddingTop: 12,
              marginBottom: 12,
            }}
          >
            <label style={{ display: 'flex', gap: 8, alignItems: 'center', marginBottom: 8 }}>
              <input
                type="checkbox"
                disabled={dis}
                checked={!!form.funrural_animais_retem}
                onChange={(e) => set('funrural_animais_retem', e.target.checked)}
              />
              Reter Funrural/SENAR na compra de gado de produtor rural pessoa física (só vale para
              empresa pessoa jurídica)
            </label>
            <div className="tauze-input-grid grid-col-2">
              <Campo
                rotulo="INSS + RAT na compra de gado (%)"
                ajuda="Padrão provisório 1,3%. Confirme com o contador."
              >
                <input
                  className="tauze-input"
                  inputMode="decimal"
                  disabled={dis}
                  value={form.funrural_animais_aliq_inss ?? ''}
                  onChange={(e) => set('funrural_animais_aliq_inss', e.target.value)}
                />
              </Campo>
              <Campo rotulo="SENAR na compra de gado (%)" ajuda="Padrão provisório 0,2%.">
                <input
                  className="tauze-input"
                  inputMode="decimal"
                  disabled={dis}
                  value={form.funrural_animais_aliq_senar ?? ''}
                  onChange={(e) => set('funrural_animais_aliq_senar', e.target.value)}
                />
              </Campo>
              <Campo
                rotulo="Dia de vencimento da guia (mês seguinte)"
                ajuda="De 1 a 28. Padrão: dia 20."
              >
                <input
                  className="tauze-input"
                  inputMode="numeric"
                  disabled={dis}
                  value={form.funrural_animais_dia_venc ?? ''}
                  onChange={(e) => set('funrural_animais_dia_venc', e.target.value)}
                />
              </Campo>
            </div>
            <div style={{ fontSize: 12, opacity: 0.7, marginTop: 4 }}>
              Por fornecedor, marque "não retém" no cadastro; em cada compra dá para zerar a
              retenção informando o motivo.
            </div>
          </div>
          <div className="tauze-input-grid grid-col-2">
            <Campo
              rotulo="Funrural na compra (%)"
              ajuda="Vira o valor sugerido na entrada da nota; pode ser ajustado em cada nota."
            >
              <input
                className="tauze-input"
                inputMode="decimal"
                disabled={dis}
                value={form.funrural_aliquota_compra ?? ''}
                onChange={(e) => set('funrural_aliquota_compra', e.target.value)}
              />
            </Campo>
            <Campo
              rotulo="Funrural na venda (%)"
              ajuda="Quando a sua empresa retém/recolhe na venda."
            >
              <input
                className="tauze-input"
                inputMode="decimal"
                disabled={dis}
                value={form.funrural_aliquota_venda ?? ''}
                onChange={(e) => set('funrural_aliquota_venda', e.target.value)}
              />
            </Campo>
            <Campo
              rotulo="Base do Funrural na venda"
              ajuda="Valor sobre o qual o comprador calcula a retenção no acerto do romaneio. Padrão provisório: confirmar com o contador."
            >
              <select
                className="tauze-input"
                disabled={dis}
                value={form.funrural_venda_base || 'BRUTO_BONIF'}
                onChange={(e) => set('funrural_venda_base', e.target.value)}
              >
                <option value="BRUTO">Valor bruto</option>
                <option value="BRUTO_BONIF">Bruto + bonificações (padrão: valor da nota)</option>
                <option value="BRUTO_BONIF_DESC">Bruto + bonificações − descontos</option>
              </select>
            </Campo>
            <Campo rotulo="RAT (%)">
              <input
                className="tauze-input"
                inputMode="decimal"
                disabled={dis}
                value={form.rat_aliquota_compra ?? ''}
                onChange={(e) => set('rat_aliquota_compra', e.target.value)}
              />
            </Campo>
            <Campo rotulo="SENAR (%)">
              <input
                className="tauze-input"
                inputMode="decimal"
                disabled={dis}
                value={form.senar_aliquota_compra ?? ''}
                onChange={(e) => set('senar_aliquota_compra', e.target.value)}
              />
            </Campo>
          </div>
        </section>

        <section className="glass-card" style={{ padding: 20 }}>
          <h3 style={{ marginTop: 0 }}>Adiantamentos de clientes e fornecedores</h3>
          <Campo
            rotulo="No LCDPR"
            ajuda="O adiantamento em dinheiro é receita/despesa no dia em que o dinheiro entra/sai. A compensação contra a nota não é dinheiro e nunca vai ao LCDPR."
          >
            <select
              className="tauze-input"
              disabled={dis}
              value={form.adiantamento_lcdpr}
              onChange={(e) => set('adiantamento_lcdpr', e.target.value)}
            >
              <option value="DATA_DO_DINHEIRO">Lançar na data do dinheiro (padrão)</option>
              <option value="NAO_LANCAR">Não lançar: meu contador faz à parte</option>
            </select>
          </Campo>
          <label style={{ display: 'flex', gap: 8, alignItems: 'center', marginTop: 12 }}>
            <input
              type="checkbox"
              disabled={dis}
              checked={!!form.adiantamento_desconta_limite}
              onChange={(e) => set('adiantamento_desconta_limite', e.target.checked)}
            />
            Abater os adiantamentos do cliente do limite de crédito usado
          </label>
          <div className="tauze-input-grid grid-col-2" style={{ marginTop: 12 }}>
            <Campo
              rotulo="Conta contábil: adiantamento de clientes"
              ajuda="Informativo para o contador (normalmente passivo). Empresas PJ."
            >
              <input
                className="tauze-input"
                disabled={dis}
                maxLength={60}
                value={form.conta_contabil_adiant_clientes || ''}
                onChange={(e) => set('conta_contabil_adiant_clientes', e.target.value)}
              />
            </Campo>
            <Campo
              rotulo="Conta contábil: adiantamento a fornecedores"
              ajuda="Informativo para o contador (normalmente ativo). Empresas PJ."
            >
              <input
                className="tauze-input"
                disabled={dis}
                maxLength={60}
                value={form.conta_contabil_adiant_fornecedores || ''}
                onChange={(e) => set('conta_contabil_adiant_fornecedores', e.target.value)}
              />
            </Campo>
            <Campo
              rotulo="Alertar adiantamento sem compensar há (dias)"
              ajuda="Em branco = sem alerta. Aparece na lista de adiantamentos."
            >
              <input
                className="tauze-input"
                inputMode="numeric"
                disabled={dis}
                value={form.adiantamento_alerta_dias ?? ''}
                onChange={(e) => set('adiantamento_alerta_dias', e.target.value)}
              />
            </Campo>
          </div>
        </section>

        <section className="glass-card" style={{ padding: 20 }}>
          <h3 style={{ marginTop: 0 }}>LCDPR: decisões do contador</h3>
          <div className="tauze-input-grid grid-col-2">
            <Campo
              rotulo="Valor lançado"
              ajuda="Pelo caixa, vale o que de fato entrou ou saiu (com juros e desconto)."
            >
              <select
                className="tauze-input"
                disabled={dis}
                value={form.lcdpr_valor_base}
                onChange={(e) => set('lcdpr_valor_base', e.target.value)}
              >
                <option value="PAGO">O valor realmente pago/recebido (padrão)</option>
                <option value="TITULO">O valor do título</option>
              </select>
            </Campo>
            <Campo
              rotulo="Barter recebido"
              ajuda="Orientação da Receita (Perguntas e Respostas do LCDPR, nº 34): a entrega do grão entra como receita e o insumo recebido como despesa, na data do recebimento, na conta 999 (numerário em trânsito)."
            >
              <select
                className="tauze-input"
                disabled={dis}
                value={form.barter_lcdpr}
                onChange={(e) => set('barter_lcdpr', e.target.value)}
              >
                <option value="NA_RECEBIMENTO">
                  Receita e despesa na data do recebimento, conta 999 (padrão)
                </option>
                <option value="NAO_LANCAR">Não lançar</option>
              </select>
            </Campo>
            <Campo
              rotulo="Valor retido pelo comprador (Funrural)"
              ajuda="Orientação da Receita (nº 29 e 30): a receita da venda entra pelo valor bruto da nota e o valor retido pelo comprador entra como despesa, na conta 999, com o CPF/CNPJ do comprador e o número da nota. A opção 'só o líquido' deixa o Funrural fora do livro."
            >
              <select
                className="tauze-input"
                disabled={dis}
                value={form.lcdpr_retencao_modo || 'BRUTO_E_DESPESA'}
                onChange={(e) => set('lcdpr_retencao_modo', e.target.value)}
              >
                <option value="BRUTO_E_DESPESA">
                  Receita bruta e retenção como despesa (padrão)
                </option>
                <option value="LIQUIDO">Só o valor líquido recebido</option>
              </select>
            </Campo>
            <Campo
              rotulo="Parcela de financiamento (crédito rural)"
              ajuda="Confirmar com o contador. Amortização do principal não é despesa; por padrão só o juro entra no livro. A liberação do crédito não é lançada."
            >
              <select
                className="tauze-input"
                disabled={dis}
                value={form.financiamento_lcdpr || 'SO_JUROS'}
                onChange={(e) => set('financiamento_lcdpr', e.target.value)}
              >
                <option value="SO_JUROS">Só o juro (padrão provisório)</option>
                <option value="PARCELA_INTEIRA">A parcela inteira (juro + amortização)</option>
                <option value="NAO_LANCAR">Não lançar</option>
              </select>
            </Campo>
            <Campo rotulo="Natureza: adiantamento recebido" ajuda="2 dígitos da tabela do LCDPR.">
              <input
                className="tauze-input"
                disabled={dis}
                maxLength={2}
                value={form.lcdpr_natureza_adiant_receita || ''}
                onChange={(e) => set('lcdpr_natureza_adiant_receita', e.target.value)}
              />
            </Campo>
            <Campo rotulo="Natureza: adiantamento pago" ajuda="2 dígitos da tabela do LCDPR.">
              <input
                className="tauze-input"
                disabled={dis}
                maxLength={2}
                value={form.lcdpr_natureza_adiant_despesa || ''}
                onChange={(e) => set('lcdpr_natureza_adiant_despesa', e.target.value)}
              />
            </Campo>
          </div>
        </section>

        <section className="glass-card" style={{ padding: 20 }}>
          <Campo rotulo="Observações para o contador">
            <textarea
              className="tauze-input"
              rows={3}
              maxLength={500}
              disabled={dis}
              value={form.observacoes || ''}
              onChange={(e) => set('observacoes', e.target.value)}
            />
          </Campo>
        </section>

        {podeEditar ? (
          <div>
            <button type="submit" className="primary-btn" disabled={salvando}>
              <Save size={18} />
              {salvando ? 'SALVANDO...' : 'SALVAR CONFIGURAÇÃO'}
            </button>
          </div>
        ) : (
          <p style={{ opacity: 0.7 }}>
            Seu perfil pode consultar, mas não alterar, esta configuração.
          </p>
        )}
      </form>
    </div>
  );
};

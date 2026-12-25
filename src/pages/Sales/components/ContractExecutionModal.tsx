/**
 * Execução do contrato: entregas (notas de saída vinculadas) abatendo o saldo e fixações
 * parciais de preço. Tudo vem do banco (notas_saida.contrato_id e contratos_fixacoes).
 */
import { lerTudo } from '../../../utils/supabasePaging';
import { AjustesHedgeNoFinanceiro } from '../../../components/AjustesHedgeNoFinanceiro';
import { concordar } from '../../../lib/concordar';
import React, { useCallback, useEffect, useState } from 'react';
import { Layers, Trash2, Plus } from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { traduzErroVendas } from '../../../lib/vendasErros';
import { formatDateBR, getTodayStr, parseLocalDate } from '../../../utils/date';
import {
  converterParaContrato,
  itensNaoConvertidos,
  minimoDeEntrega,
  situacaoDaEntrega,
} from '../../../lib/contratoEntrega';
import { useFonteMercado } from '../../../hooks/useMercado';
import {
  arrobasDeContratos,
  contratosParaArrobas,
  precoLiquidoEsperado,
  resultadoDoHedge,
} from '../../../lib/hedgeContrato';
import { CampoMoeda, CampoNumero } from '../../../components/Form/CampoNumero';
import { jaGravado, useEnvioUnico } from '../../../hooks/useEnvioUnico';
import { moedaDoContrato, SIMBOLO_DA_MOEDA } from '../../../utils/contratoObjeto';

interface Props {
  isOpen: boolean;
  onClose: () => void;
  contrato: any | null;
  podeEscrever: boolean;
  podeExcluir: boolean;
  /** Chamado depois de encerrar/reabrir, para a lista de contratos recarregar. */
  onAlterado?: () => void;
}

// kg como base: t = 1000 kg; @ = 15 kg (arroba de carcaça). Outras unidades não convertem.
const KG_POR: Record<string, number> = { kg: 1, t: 1000, ton: 1000, '@': 15, arroba: 15 };
const paraUnidade = (qtd: number, de: string, para: string): number | null => {
  const a = de.trim().toLowerCase();
  const b = para.trim().toLowerCase();
  if (a === b) {
    return qtd;
  }
  return KG_POR[a] && KG_POR[b] ? (qtd * KG_POR[a]) / KG_POR[b] : null;
};

const num = (v: number, casas = 2) =>
  Number(v || 0).toLocaleString('pt-BR', {
    minimumFractionDigits: casas,
    maximumFractionDigits: casas,
  });

export const ContractExecutionModal: React.FC<Props> = ({
  isOpen,
  onClose,
  contrato,
  podeEscrever,
  podeExcluir,
  onAlterado,
}) => {
  const { activeTenantId } = useTenant();
  const { confirm } = useConfirm();
  const [loading, setLoading] = useState(false);
  const [notas, setNotas] = useState<any[]>([]);
  const [fixacoes, setFixacoes] = useState<any[]>([]);
  const [hedges, setHedges] = useState<any[]>([]);
  const [hedgeCfg, setHedgeCfg] = useState<{ tamanho: string; base: string }>({
    tamanho: '',
    base: '0',
  });
  const [precoAjuste, setPrecoAjuste] = useState<Record<string, string>>({});
  const [cepea, setCepea] = useState<number | null>(null);
  const [volumeEntregue, setVolumeEntregue] = useState<number | null>(null);
  const [encerr, setEncerr] = useState<{
    status: string;
    motivo: string | null;
    em: string | null;
    obs: string | null;
  } | null>(null);
  const [encerrando, setEncerrando] = useState(false);
  const [motivoEncerra, setMotivoEncerra] = useState('');
  const fonte = useFonteMercado();
  const [novoHedge, setNovoHedge] = useState({
    instrumento: 'FUTURO_B3',
    vencimento: '',
    quantidade: '',
    preco: '',
    corretora: '',
    contratos: '',
    custos: '',
  });
  const [precoEncerra, setPrecoEncerra] = useState<Record<string, string>>({});
  const [barter, setBarter] = useState<any[]>([]);
  const [produtos, setProdutos] = useState<any[]>([]);
  const [depositos, setDepositos] = useState<any[]>([]);
  const [depositoRecebe, setDepositoRecebe] = useState('');
  const [novoBarter, setNovoBarter] = useState({
    produto_id: '',
    descricao: '',
    quantidade: '',
    unidade: '',
    valor_unitario: '',
    data: '',
  });
  const [cron, setCron] = useState<any[]>([]);
  const [novaParc, setNovaParc] = useState({ data: getTodayStr(), valor: '', obs: '' });
  const [nParcelas, setNParcelas] = useState('');
  const [nova, setNova] = useState({ data: getTodayStr(), quantidade: '', preco: '', obs: '' });

  const { enviar, ocupado, idDoEnvio, concluirEnvio } = useEnvioUnico();

  const contratoId: string | undefined = contrato?.id;
  const carregar = useCallback(async () => {
    if (!contratoId || !activeTenantId) {
      return;
    }
    setLoading(true);
    const [n, f, cr, bt, pr, dp, hd, cq, ve, vc] = await Promise.all([
      supabase
        .from('notas_saida')
        .select(
          'id, numero_nota, data_emissao, status, valor_total, notas_saida_itens(quantidade, unidade, base_peso)'
        )
        .eq('tenant_id', activeTenantId)
        .eq('contrato_id', contratoId)
        .order('data_emissao', { ascending: false }),
      supabase
        .from('contratos_fixacoes')
        .select('id, data_fixacao, quantidade, preco_unitario, observacao')
        .eq('tenant_id', activeTenantId)
        .eq('contrato_id', contratoId)
        .order('data_fixacao', { ascending: false }),
      supabase
        .from('contratos_cronograma')
        .select('id, data_prevista, valor, status, observacao')
        .eq('tenant_id', activeTenantId)
        .eq('contrato_id', contratoId)
        .order('data_prevista', { ascending: true }),
      supabase
        .from('contratos_barter')
        .select(
          'id, produto_id, descricao, quantidade, unidade, valor_unitario, data_prevista, status'
        )
        .eq('tenant_id', activeTenantId)
        .eq('contrato_id', contratoId)
        .order('created_at', { ascending: true }),
      lerTudo<any>(
        supabase
          .from('produtos')
          .select('id, nome, unidade')
          .eq('tenant_id', activeTenantId)
          .is('deleted_at', null)
          .order('nome')
          .order('id')
      ),
      supabase
        .from('depositos')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .order('nome')
        .limit(100),
      supabase
        .from('contratos_hedge')
        .select(
          'id, instrumento, vencimento, quantidade_arroba, preco_travado, corretora, status, preco_encerramento, contratos_qtd, tamanho_contrato_arroba, preco_ajuste_atual, preco_ajuste_data, custos'
        )
        .eq('tenant_id', activeTenantId)
        .eq('contrato_id', contratoId)
        .order('vencimento', { ascending: true }),
      supabase
        .from('vw_mercado_cotacoes')
        .select('value')
        .eq('indicator', 'boi_gordo_cepea')
        .eq('principal', true)
        .order('date', { ascending: false })
        .limit(1),
      supabase
        .from('contratos')
        .select('volume_entregue, status, encerramento_motivo, encerrado_em, encerramento_obs')
        .eq('tenant_id', activeTenantId)
        .eq('id', contratoId)
        .maybeSingle(),
      supabase
        .from('vendas_config')
        .select('hedge_tamanho_contrato_arroba, diferencial_base_praca')
        .eq('tenant_id', activeTenantId)
        .maybeSingle(),
    ]);
    setHedgeCfg({
      tamanho:
        vc.data?.hedge_tamanho_contrato_arroba != null
          ? String(vc.data.hedge_tamanho_contrato_arroba)
          : '',
      base: String(vc.data?.diferencial_base_praca ?? 0),
    });
    setVolumeEntregue(ve.data ? Number(ve.data.volume_entregue) : null);
    setEncerr(
      ve.data
        ? {
            status: String(ve.data.status || 'active'),
            motivo: ve.data.encerramento_motivo ?? null,
            em: ve.data.encerrado_em ?? null,
            obs: ve.data.encerramento_obs ?? null,
          }
        : null
    );
    setHedges(hd.data || []);
    setCepea(cq.data?.[0] ? Number(cq.data[0].value) : null);
    setCron(cr.data || []);
    setBarter(bt.data || []);
    setProdutos(pr.data || []);
    setDepositos(dp.data || []);
    setNotas(n.data || []);
    setFixacoes(f.data || []);
    setLoading(false);
  }, [contratoId, activeTenantId]);

  useEffect(() => {
    if (isOpen) {
      queueMicrotask(() => {
        void carregar();
      });
    }
  }, [isOpen, carregar]);

  if (!contrato) {
    return null;
  }

  const unidade = String(contrato.objeto?.unidade || contrato.unidade || '');
  // valores do próprio contrato seguem a moeda dele; hedge e barter são sempre em reais
  const simbolo = SIMBOLO_DA_MOEDA[moedaDoContrato(contrato)];
  const emReais = simbolo === 'R$';
  const contratado = Number(contrato.objeto?.quantidade || contrato.quantidade || 0);
  const ativas = notas.filter((n) => n.status !== 'canceled');
  // Fonte única: contratos.volume_entregue, mantido pelo banco (notas não canceladas, na unidade do contrato).
  // A soma local só serve de reserva enquanto a leitura do servidor não chegou.
  const somaLocal = ativas.reduce(
    (a, n) =>
      a +
      (n.notas_saida_itens || []).reduce(
        (b: number, i: any) =>
          b +
          (converterParaContrato(
            Number(i.quantidade || 0),
            String(i.unidade || ''),
            i.base_peso,
            unidade
          ) ?? 0),
        0
      ),
    0
  );
  // ROM-01: item entregue em unidade que não vira a do contrato não soma; antes sumia sem aviso.
  const naoConvertidos = unidade
    ? itensNaoConvertidos(
        ativas.flatMap((n) => n.notas_saida_itens || []),
        unidade
      )
    : [];
  const entregue = volumeEntregue ?? somaLocal;
  const situacao = situacaoDaEntrega({
    contratado,
    entregue,
    toleranciaPct: contrato.tolerancia_pct === null ? null : Number(contrato.tolerancia_pct),
    multaPct: contrato.multa_pct === null ? null : Number(contrato.multa_pct),
    precoUnitario: Number(contrato.objeto?.preco || contrato.preco_unitario || 0),
    entregaFim: contrato.entrega_fim || contrato.data_fim || null,
    hoje: getTodayStr(),
  });
  const fixado = fixacoes.reduce((a, f) => a + Number(f.quantidade || 0), 0);
  const precoMedio =
    fixado > 0
      ? fixacoes.reduce((a, f) => a + Number(f.quantidade) * Number(f.preco_unitario), 0) / fixado
      : 0;
  const aFixar = Math.max(0, contratado - fixado);
  const minimoEntrega = minimoDeEntrega(contratado, Number(contrato.tolerancia_pct) || 0);
  const { saldo } = situacao;
  const pct = contratado > 0 ? Math.min(100, (entregue / contratado) * 100) : 0;
  const mecanismo = contrato.objeto?.mecanismo || contrato.mecanismo_preco || '';
  const aprovado = !contrato.aprovacao || contrato.aprovacao === 'APROVADO';
  const permiteFixar = aprovado && (mecanismo === 'to_fix' || mecanismo === 'exchange');

  const valorContrato = Math.max(
    Number(contrato.valor_total || 0),
    Number(contrato.valor_fixado || 0)
  );
  const programado = cron.reduce((a, p) => a + Number(p.valor || 0), 0);

  const inserirParcelas = async (
    linhas: { id?: string; data_prevista: string; valor: number; observacao?: string | null }[]
  ) => {
    const { error } = await supabase
      .from('contratos_cronograma')
      .insert(linhas.map((l) => ({ tenant_id: activeTenantId, contrato_id: contrato.id, ...l })));
    if (error && !jaGravado(error)) {
      toast.error(`Não foi possível salvar: ${traduzErroVendas(error)}`);
      return false;
    }
    void carregar();
    return true;
  };

  const adicionarParcela = async () => {
    const v = parseFloat(novaParc.valor);
    if (!(v > 0) || !novaParc.data) {
      toast.error('Informe data e valor maiores que zero.');
      return;
    }
    if (
      await inserirParcelas([
        {
          id: idDoEnvio('parcela'),
          data_prevista: novaParc.data,
          valor: v,
          observacao: novaParc.obs.trim() || null,
        },
      ])
    ) {
      concluirEnvio('parcela');
      setNovaParc({ data: getTodayStr(), valor: '', obs: '' });
    }
  };

  const gerarParcelas = async () => {
    const n = parseInt(nParcelas, 10);
    const restante = valorContrato - programado;
    if (!(n >= 1 && n <= 60) || !(restante > 0)) {
      toast.error(
        restante > 0 ? 'Informe de 1 a 60 parcelas.' : 'O contrato não tem valor a programar.'
      );
      return;
    }
    const base = Math.floor((restante / n) * 100) / 100;
    const linhas = Array.from({ length: n }, (_, i) => {
      const d = parseLocalDate(novaParc.data);
      // dia 31 em mês curto vira o último dia dele, e não o começo do mês seguinte
      const dia = d.getDate();
      d.setDate(1);
      d.setMonth(d.getMonth() + i);
      d.setDate(Math.min(dia, new Date(d.getFullYear(), d.getMonth() + 1, 0).getDate()));
      const iso = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
      const valor = i === n - 1 ? Math.round((restante - base * (n - 1)) * 100) / 100 : base;
      return { data_prevista: iso, valor, observacao: `Parcela ${i + 1}/${n}` };
    });
    if (await inserirParcelas(linhas)) {
      setNParcelas('');
    }
  };

  const alternarParcela = async (p: any) => {
    const { data, error } = await supabase
      .from('contratos_cronograma')
      .update({ status: p.status === 'FATURADA' ? 'PREVISTA' : 'FATURADA' })
      .eq('id', p.id)
      .select('id');
    if (error || !data || data.length === 0) {
      toast.error(
        error
          ? `Não foi possível atualizar: ${traduzErroVendas(error)}`
          : 'Não foi possível atualizar (sem permissão).'
      );
      return;
    }
    void carregar();
  };

  const removerParcela = async (id: string) => {
    if (
      !(await confirm({
        title: 'Remover a parcela do cronograma?',
        description: 'Ela deixa de entrar na previsão de recebimento deste contrato.',
        confirmText: 'Remover',
        cancelText: 'Manter',
        variant: 'danger',
      }))
    ) {
      return;
    }
    const { data, error } = await supabase
      .from('contratos_cronograma')
      .delete()
      .eq('id', id)
      .select('id');
    if (error || !data || data.length === 0) {
      toast.error(
        error
          ? `Não foi possível remover: ${traduzErroVendas(error)}`
          : 'Não foi possível remover (sem permissão).'
      );
      return;
    }
    void carregar();
  };
  const NOME_INSTRUMENTO: Record<string, string> = {
    FUTURO_B3: 'Futuro B3',
    NDF: 'NDF',
    OPCAO_PUT: 'Opção de venda (put)',
    TERMO: 'Termo',
    OUTRO: 'Outro',
  };
  const arrobasContrato = contratado > 0 && unidade ? paraUnidade(contratado, unidade, '@') : null;
  const hedgeAberto = hedges
    .filter((h) => h.status === 'ABERTA')
    .reduce((a, h) => a + Number(h.quantidade_arroba || 0), 0);
  // Venda protegida: ganha quando o mercado cai abaixo do preço travado.
  const resultadoHedge = (h: any) => resultadoDoHedge(h);
  const descricaoSituacao = (h: any) => {
    if (h.status === 'ENCERRADA') {
      return `encerrada a R$ ${num(h.preco_encerramento)}`;
    }
    if (h.preco_ajuste_atual) {
      return `aberta, ajuste R$ ${num(h.preco_ajuste_atual)} em ${formatDateBR(h.preco_ajuste_data)}`;
    }
    return 'aberta';
  };
  const tamanhoCfg = parseFloat(hedgeCfg.tamanho);
  const baseCfg = parseFloat(hedgeCfg.base) || 0;
  const contratosNovo = parseInt(novoHedge.contratos, 10);
  const qtdPorContratos =
    contratosNovo > 0 && tamanhoCfg > 0 ? arrobasDeContratos(contratosNovo, tamanhoCfg) : null;
  const cobertura =
    arrobasContrato !== null && arrobasContrato > 0 && tamanhoCfg > 0
      ? contratosParaArrobas(arrobasContrato, tamanhoCfg)
      : null;

  const salvarConfigHedge = async () => {
    const t = hedgeCfg.tamanho.trim() === '' ? null : parseFloat(hedgeCfg.tamanho);
    if (t !== null && !(t > 0)) {
      toast.error('O tamanho do contrato deve ser maior que zero.');
      return;
    }
    const { error } = await supabase.rpc('definir_config_hedge', {
      p_tamanho: t,
      p_base: parseFloat(hedgeCfg.base) || 0,
    });
    if (error) {
      toast.error(`Não foi possível salvar: ${traduzErroVendas(error)}`);
      return;
    }
    toast.success('Configuração do hedge salva.');
    void carregar();
  };

  const registrarAjuste = async (h: any) => {
    const p = parseFloat(precoAjuste[h.id] || '');
    if (!(p > 0)) {
      toast.error('Informe o preço de ajuste do dia (R$/@).');
      return;
    }
    const { data, error } = await supabase.rpc('hedge_registrar_ajuste', {
      p_hedge: h.id,
      p_data: getTodayStr(),
      p_preco: p,
    });
    if (error) {
      toast.error(`Não foi possível registrar: ${traduzErroVendas(error)}`);
      return;
    }
    toast.success(
      `Ajuste registrado: ${Number(data) >= 0 ? 'a receber' : 'a pagar'} R$ ${num(Math.abs(Number(data)))}.`
    );
    setPrecoAjuste({ ...precoAjuste, [h.id]: '' });
    void carregar();
  };

  const adicionarHedge = async () => {
    const q = qtdPorContratos ?? parseFloat(novoHedge.quantidade);
    const p = parseFloat(novoHedge.preco);
    if (!novoHedge.vencimento || !(q > 0) || !(p > 0)) {
      toast.error('Informe vencimento, quantidade em @ e preço travado maiores que zero.');
      return;
    }
    if (
      novoHedge.vencimento < getTodayStr() &&
      !(await confirm({
        title: 'Vencimento no passado',
        description: `O vencimento ${formatDateBR(novoHedge.vencimento)} já passou. Registre assim só se for uma operação antiga.`,
        confirmText: 'Registrar mesmo assim',
        cancelText: 'Corrigir a data',
        variant: 'warning',
      }))
    ) {
      return;
    }
    const { error } = await supabase.from('contratos_hedge').insert({
      id: idDoEnvio('hedge'),
      tenant_id: activeTenantId,
      contrato_id: contratoId,
      instrumento: novoHedge.instrumento,
      vencimento: novoHedge.vencimento,
      quantidade_arroba: q,
      preco_travado: p,
      corretora: novoHedge.corretora.trim() || null,
      custos: parseFloat(novoHedge.custos) || 0,
      ...(qtdPorContratos !== null
        ? { contratos_qtd: contratosNovo, tamanho_contrato_arroba: tamanhoCfg }
        : {}),
    });
    if (error && !jaGravado(error)) {
      toast.error(`Não foi possível salvar: ${traduzErroVendas(error)}`);
      return;
    }
    if (error) {
      toast('Esta operação já tinha sido gravada. Confira a lista.');
    }
    concluirEnvio('hedge');
    setNovoHedge({
      instrumento: 'FUTURO_B3',
      vencimento: '',
      quantidade: '',
      preco: '',
      corretora: '',
      contratos: '',
      custos: '',
    });
    void carregar();
  };

  const encerrarHedge = async (h: any) => {
    const p = parseFloat(precoEncerra[h.id] || '');
    if (!(p > 0)) {
      toast.error('Informe o preço de encerramento (R$/@).');
      return;
    }
    const { data, error } = await supabase
      .from('contratos_hedge')
      .update({ status: 'ENCERRADA', preco_encerramento: p, encerrada_em: getTodayStr() })
      .eq('id', h.id)
      .select('id');
    if (error || !data || data.length === 0) {
      toast.error(
        error
          ? `Não foi possível encerrar: ${traduzErroVendas(error)}`
          : 'Não foi possível encerrar (sem permissão).'
      );
      return;
    }
    void carregar();
  };

  const removerHedge = async (id: string) => {
    if (
      !(await confirm({
        title: 'Remover o hedge?',
        description: 'A posição deixa de ser acompanhada neste contrato.',
        confirmText: 'Remover',
        cancelText: 'Manter',
        variant: 'danger',
      }))
    ) {
      return;
    }
    const { data, error } = await supabase
      .from('contratos_hedge')
      .delete()
      .eq('id', id)
      .select('id');
    if (error || !data || data.length === 0) {
      toast.error(
        error
          ? `Não foi possível remover: ${traduzErroVendas(error)}`
          : 'Não foi possível remover (sem permissão).'
      );
      return;
    }
    void carregar();
  };

  const valorBarterAtivo = barter
    .filter((b) => b.status !== 'CANCELADO')
    .reduce((a, b) => a + Number(b.quantidade || 0) * Number(b.valor_unitario || 0), 0);
  const valorBarterRecebido = barter
    .filter((b) => b.status === 'RECEBIDO')
    .reduce((a, b) => a + Number(b.quantidade || 0) * Number(b.valor_unitario || 0), 0);

  const adicionarBarter = async () => {
    const q = parseFloat(novoBarter.quantidade);
    const v = parseFloat(novoBarter.valor_unitario);
    const produto = produtos.find((p) => p.id === novoBarter.produto_id);
    const descricao = (novoBarter.descricao || produto?.nome || '').trim();
    const un = (novoBarter.unidade || produto?.unidade || '').trim();
    if (!descricao || !un || !(q > 0) || !(v >= 0) || Number.isNaN(v)) {
      toast.error('Informe o produto ou descrição, unidade, quantidade e valor de referência.');
      return;
    }
    const { error } = await supabase.from('contratos_barter').insert({
      id: idDoEnvio('barter'),
      tenant_id: activeTenantId,
      contrato_id: contratoId,
      produto_id: novoBarter.produto_id || null,
      descricao,
      quantidade: q,
      unidade: un,
      valor_unitario: v,
      data_prevista: novoBarter.data || null,
    });
    if (error && !jaGravado(error)) {
      toast.error(`Não foi possível salvar: ${traduzErroVendas(error)}`);
      return;
    }
    if (error) {
      toast('Esta contrapartida já tinha sido gravada. Confira a lista.');
    }
    concluirEnvio('barter');
    setNovoBarter({
      produto_id: '',
      descricao: '',
      quantidade: '',
      unidade: '',
      valor_unitario: '',
      data: '',
    });
    void carregar();
  };

  const receberBarter = async (b: any) => {
    if (b.produto_id && !depositoRecebe) {
      toast.error('Escolha o depósito onde a contrapartida será recebida.');
      return;
    }
    const { error } = await supabase.rpc('receber_barter', {
      p_id: b.id,
      p_deposito: depositoRecebe || null,
    });
    if (error) {
      toast.error(`Não foi possível salvar: ${traduzErroVendas(error)}`);
      return;
    }
    toast.success(
      `${
        b.produto_id ? 'Recebido e lançado no estoque.' : 'Recebimento registrado.'
      } O valor virou adiantamento do cliente: compense em Financeiro > Adiantamentos.`
    );
    void carregar();
  };

  const removerBarter = async (b: any) => {
    if (
      !(await confirm({
        title: 'Remover a troca (barter)?',
        description: 'O item some do contrato.',
        confirmText: 'Remover',
        cancelText: 'Manter',
        variant: 'danger',
      }))
    ) {
      return;
    }
    const { data, error } = await supabase
      .from('contratos_barter')
      .delete()
      .eq('id', b.id)
      .select('id');
    if (error || !data || data.length === 0) {
      toast.error(
        error
          ? `Não foi possível remover: ${traduzErroVendas(error)}`
          : 'Não foi possível remover (sem permissão).'
      );
      return;
    }
    void carregar();
  };

  const adicionarFixacao = async () => {
    const q = parseFloat(nova.quantidade);
    const p = parseFloat(nova.preco);
    if (!(q > 0) || !(p > 0)) {
      toast.error('Informe quantidade e preço maiores que zero.');
      return;
    }
    if (nova.data > getTodayStr()) {
      toast.error('A data da fixação não pode ser futura: ela registra um preço já combinado.');
      return;
    }
    const { error } = await supabase.from('contratos_fixacoes').insert({
      id: idDoEnvio('fixar'),
      tenant_id: activeTenantId,
      contrato_id: contrato.id,
      data_fixacao: nova.data,
      quantidade: q,
      preco_unitario: p,
      observacao: nova.obs.trim() || null,
    });
    if (error) {
      if (!jaGravado(error)) {
        toast.error(`Não foi possível salvar: ${traduzErroVendas(error)}`);
        return;
      }
      toast('Esta fixação já tinha sido gravada. Confira a lista.');
    } else {
      toast.success('Fixação registrada.');
    }
    concluirEnvio('fixar');
    setNova({ data: getTodayStr(), quantidade: '', preco: '', obs: '' });
    void carregar();
    onAlterado?.();
  };

  const encerrarContrato = async () => {
    const motivo = motivoEncerra.trim();
    if (motivo.length < 5) {
      toast.error('Informe o motivo do encerramento (mínimo 5 caracteres).');
      return;
    }
    if (
      !(await confirm({
        title: 'Encerrar o contrato?',
        description:
          saldo > 0
            ? `Ficam ${num(saldo, 0)} ${unidade} sem entrega e o contrato deixa de receber notas até ser reaberto.`
            : 'O contrato deixa de receber notas até ser reaberto.',
        confirmText: 'Encerrar',
        cancelText: 'Manter vigente',
        variant: 'danger',
      }))
    ) {
      return;
    }
    const { error } = await supabase.rpc('contrato_encerrar', {
      p_contrato_id: contrato.id,
      p_motivo: motivo,
    });
    if (error) {
      toast.error(`Não foi possível encerrar: ${traduzErroVendas(error)}`);
      return;
    }
    toast.success('Contrato encerrado.');
    setEncerrando(false);
    setMotivoEncerra('');
    void carregar();
    onAlterado?.();
  };

  const reabrirContrato = async () => {
    if (
      !(await confirm({
        title: 'Reabrir o contrato?',
        description: 'O contrato volta a ficar vigente e pode receber novas notas.',
        confirmText: 'Reabrir',
        cancelText: 'Manter encerrado',
        variant: 'danger',
      }))
    ) {
      return;
    }
    const { error } = await supabase.rpc('contrato_reabrir', { p_contrato_id: contrato.id });
    if (error) {
      toast.error(`Não foi possível reabrir: ${traduzErroVendas(error)}`);
      return;
    }
    toast.success('Contrato reaberto.');
    void carregar();
    onAlterado?.();
  };

  const removerFixacao = async (id: string) => {
    if (
      !(await confirm({
        title: 'Remover a fixação de preço?',
        description: 'O volume volta a ficar sem preço fixado e o preço médio do contrato muda.',
        confirmText: 'Remover',
        cancelText: 'Manter',
        variant: 'danger',
      }))
    ) {
      return;
    }
    const { data, error } = await supabase
      .from('contratos_fixacoes')
      .delete()
      .eq('id', id)
      .select('id');
    if (error || !data || data.length === 0) {
      toast.error(
        error
          ? `Não foi possível remover: ${traduzErroVendas(error)}`
          : 'Não foi possível remover (sem permissão).'
      );
      return;
    }
    void carregar();
    onAlterado?.();
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={(e) => {
        e.preventDefault();
        onClose();
      }}
      title={`Execução do contrato ${contrato.numero_contrato || String(contrato.id).slice(0, 8).toUpperCase()}`}
      subtitle="Entregas pelas notas vinculadas e fixações parciais de preço."
      icon={Layers}
      size="xlarge"
      submitLabel="Fechar"
      loading={loading}
    >
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <h4 className="tauze-section-title">Situação do contrato</h4>
        </div>
        {encerr?.status === 'completed' ? (
          <>
            <p style={{ fontSize: 13, fontWeight: 700 }}>
              Encerrado{' '}
              {encerr.motivo === 'ENTREGA'
                ? 'por entrega'
                : encerr.motivo === 'MANUAL'
                  ? 'manualmente'
                  : ''}
              {encerr.em ? ` em ${formatDateBR(encerr.em)}` : ''}.
            </p>
            {encerr.obs && (
              <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>Motivo: {encerr.obs}</p>
            )}
            {encerr.motivo === 'ENTREGA' && (
              <small style={{ color: 'hsl(var(--text-muted))' }}>
                Fechou sozinho porque a entrega atingiu o mínimo do contrato. Se uma nota for
                cancelada e o entregue cair abaixo do mínimo, ele volta a ficar vigente.
              </small>
            )}
            {podeEscrever && (
              <div>
                <button
                  type="button"
                  className="glass-btn secondary"
                  disabled={ocupado('situacao')}
                  onClick={() => enviar('situacao', reabrirContrato)}
                >
                  Reabrir contrato
                </button>
              </div>
            )}
          </>
        ) : (
          <>
            <p style={{ fontSize: 13, fontWeight: 700 }}>Vigente.</p>
            {contratado > 0 && (
              <small style={{ color: 'hsl(var(--text-muted))' }}>
                Fecha sozinho quando o entregue chega a {num(minimoEntrega, 0)} {unidade}
                {Number(contrato.tolerancia_pct) > 0
                  ? ` (contratado menos ${num(Number(contrato.tolerancia_pct), 0)}% de tolerância)`
                  : ' (o contratado inteiro)'}
                {permiteFixar ? ', com todo o volume entregue já fixado' : ''}.
              </small>
            )}
            {podeEscrever && aprovado && !encerrando && (
              <div>
                <button
                  type="button"
                  className="glass-btn secondary"
                  onClick={() => setEncerrando(true)}
                >
                  Encerrar contrato
                </button>
              </div>
            )}
            {podeEscrever && aprovado && encerrando && (
              <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center' }}>
                <input
                  className="tauze-input"
                  style={{ flex: 1, minWidth: 220 }}
                  placeholder="Motivo do encerramento (mínimo 5 caracteres)"
                  value={motivoEncerra}
                  onChange={(e) => setMotivoEncerra(e.target.value)}
                />
                <button
                  type="button"
                  className="primary-btn"
                  disabled={ocupado('situacao')}
                  onClick={() => enviar('situacao', encerrarContrato)}
                >
                  Confirmar encerramento
                </button>
                <button
                  type="button"
                  className="glass-btn secondary"
                  onClick={() => {
                    setEncerrando(false);
                    setMotivoEncerra('');
                  }}
                >
                  Voltar
                </button>
              </div>
            )}
          </>
        )}
      </section>
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <h4 className="tauze-section-title">Entregas</h4>
        </div>
        {contratado > 0 ? (
          <>
            <div
              style={{ display: 'flex', gap: 24, flexWrap: 'wrap', fontWeight: 700, fontSize: 13 }}
            >
              <span>
                Contratado: {num(contratado, 0)} {unidade}
              </span>
              <span>
                Entregue: {num(entregue, 0)} {unidade}
              </span>
              {naoConvertidos.length > 0 && (
                <span role="alert" style={{ color: 'hsl(var(--warning))' }}>
                  Fora da conta:{' '}
                  {naoConvertidos
                    .map(
                      (i) => `${num(i.quantidade, 0)} ${i.unidade}${i.vivo ? ' de peso vivo' : ''}`
                    )
                    .join(', ')}
                  . Não dá para converter para {unidade}; confira a nota.
                </span>
              )}
              <span>
                Saldo: {num(saldo, 0)} {unidade}
              </span>
            </div>
            <div
              style={{
                height: 8,
                background: 'hsl(var(--border))',
                borderRadius: 4,
                margin: '8px 0',
              }}
            >
              <div
                style={{
                  width: `${pct}%`,
                  height: '100%',
                  background: 'hsl(var(--success))',
                  borderRadius: 4,
                }}
              />
            </div>
            {situacao.dentroDaTolerancia && saldo > 0 && (
              <p style={{ fontSize: 12, color: 'hsl(var(--success))', fontWeight: 700 }}>
                Dentro da tolerância de {num(Number(contrato.tolerancia_pct), 2)}%: o contrato pode
                ser dado como cumprido.
              </p>
            )}
            {situacao.janelaVencida && (
              <p
                role="alert"
                style={{ fontSize: 12, color: 'hsl(var(--danger))', fontWeight: 700 }}
              >
                Janela de entrega vencida em{' '}
                {formatDateBR(contrato.entrega_fim || contrato.data_fim)} com saldo de{' '}
                {num(saldo, 0)} {unidade}.
                {situacao.multaEstimada !== null &&
                  ` Faltam ${num(situacao.faltaForaDaFaixa, 0)} ${unidade} além da tolerância; multa estimada sobre esse excedente: ${simbolo} ${num(situacao.multaEstimada)} (informativa; nenhum título é gerado).`}
              </p>
            )}
          </>
        ) : (
          <p style={{ fontSize: 12 }}>
            Volume do contrato não informado: o saldo não pode ser calculado.
          </p>
        )}
        {ativas.length === 0 ? (
          <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
            Nenhuma nota vinculada. Escolha este contrato ao registrar a nota de saída.
          </p>
        ) : (
          ativas.map((n) => (
            <div
              key={n.id}
              style={{
                display: 'flex',
                justifyContent: 'space-between',
                fontSize: 12,
                padding: '4px 0',
              }}
            >
              <span>
                NF {n.numero_nota} • {formatDateBR(n.data_emissao)}
              </span>
              <span>
                {(n.notas_saida_itens || [])
                  .map((i: any) => {
                    const conv = converterParaContrato(
                      Number(i.quantidade || 0),
                      String(i.unidade || ''),
                      i.base_peso,
                      unidade
                    );
                    return `${num(i.quantidade, 0)} ${i.unidade || ''}${i.base_peso === 'VIVO' ? ' (peso vivo)' : ''}${conv === null ? ' · unidade diferente do contrato, não soma' : ''}`;
                  })
                  .join(' + ') || 'sem itens'}
              </span>
            </div>
          ))
        )}
        <small style={{ color: 'hsl(var(--text-muted))' }}>
          Entram no saldo as linhas na unidade do contrato ({unidade || 'não definida'}); kg de
          carcaça, t e @ (15 kg) são convertidos entre si. Peso vivo nunca vira @. O saldo vem do
          banco e acompanha o cancelamento da nota.
        </small>
      </section>
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <h4 className="tauze-section-title">Fixações de preço</h4>
        </div>
        {!aprovado && (
          <p style={{ fontSize: 12, color: 'hsl(var(--danger))', fontWeight: 700 }}>
            Contrato {contrato.aprovacao === 'PENDENTE' ? 'aguardando aprovação' : 'rejeitado'}: não
            recebe fixações nem notas até ser aprovado.
          </p>
        )}
        {aprovado && !permiteFixar && (
          <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
            Este contrato é de preço fixo fechado: não há o que fixar. Fixações valem para contratos
            &quot;a fixar na entrega&quot; ou &quot;referência de bolsa&quot;.
          </p>
        )}
        {contratado > 0 && (
          <div
            style={{ display: 'flex', gap: 24, flexWrap: 'wrap', fontWeight: 700, fontSize: 13 }}
          >
            <span>
              Fixado: {num(fixado, 0)} {unidade}
            </span>
            <span>
              A fixar: {num(aFixar, 0)} {unidade}
            </span>
            <span>Preço médio fixado: {fixado > 0 ? `${simbolo} ${num(precoMedio)}` : '—'}</span>
          </div>
        )}
        {fixacoes.map((f) => (
          <div
            key={f.id}
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              fontSize: 12,
              padding: '4px 0',
            }}
          >
            <span>
              {formatDateBR(f.data_fixacao)} • {num(f.quantidade, 0)} {unidade} a {simbolo}{' '}
              {num(f.preco_unitario)}
              {f.observacao ? ` • ${f.observacao}` : ''}
            </span>
            {podeExcluir && (
              <button
                type="button"
                title="Remover fixação"
                onClick={() => removerFixacao(f.id)}
                style={{
                  border: 'none',
                  background: 'transparent',
                  cursor: 'pointer',
                  color: 'hsl(var(--danger))',
                }}
              >
                <Trash2 size={14} />
              </button>
            )}
          </div>
        ))}
        {podeEscrever && permiteFixar && (
          <div
            style={{
              display: 'grid',
              gridTemplateColumns: '1fr 1fr 1fr 2fr auto',
              gap: 8,
              marginTop: 12,
              alignItems: 'end',
            }}
          >
            <input
              className="tauze-input"
              type="date"
              value={nova.data}
              onChange={(e) => setNova({ ...nova, data: e.target.value })}
            />
            <CampoNumero
              casas={4}
              milharComPonto
              className="tauze-input"
              min="0"
              placeholder={`Qtd (${unidade})`}
              value={nova.quantidade}
              onChange={(e) => setNova({ ...nova, quantidade: e.target.value })}
            />
            <CampoMoeda
              className="tauze-input"
              min="0"
              placeholder={`Preço (${simbolo})`}
              value={nova.preco}
              onChange={(e) => setNova({ ...nova, preco: e.target.value })}
            />
            <input
              className="tauze-input"
              type="text"
              placeholder="Observação (opcional)"
              value={nova.obs}
              onChange={(e) => setNova({ ...nova, obs: e.target.value })}
            />
            <button
              type="button"
              className="glass-btn secondary"
              disabled={ocupado('fixar')}
              onClick={() => enviar('fixar', adicionarFixacao)}
            >
              <Plus size={14} /> {ocupado('fixar') ? 'Gravando...' : 'Fixar'}
            </button>
          </div>
        )}
      </section>
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <h4 className="tauze-section-title">Cronograma de recebimento</h4>
        </div>
        <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
          Previsão do que o contrato vai render e quando. Não gera título a receber: o título nasce
          na nota de saída.
        </p>
        {valorContrato > 0 && (
          <div
            style={{ display: 'flex', gap: 24, flexWrap: 'wrap', fontWeight: 700, fontSize: 13 }}
          >
            <span>
              Contrato: {simbolo} {num(valorContrato)}
            </span>
            <span>
              Programado: {simbolo} {num(programado)}
            </span>
            <span>
              Sem data: {simbolo} {num(Math.max(0, valorContrato - programado))}
            </span>
          </div>
        )}
        {cron.map((p) => (
          <div
            key={p.id}
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              fontSize: 12,
              padding: '4px 0',
            }}
          >
            <span style={{ textDecoration: p.status === 'FATURADA' ? 'line-through' : 'none' }}>
              {formatDateBR(p.data_prevista)} • {simbolo} {num(p.valor)}
              {p.observacao ? ` • ${p.observacao}` : ''} •{' '}
              {p.status === 'FATURADA' ? 'faturada' : 'prevista'}
            </span>
            <span style={{ display: 'flex', gap: 8 }}>
              {podeEscrever && (
                <button
                  type="button"
                  className="glass-btn secondary"
                  disabled={ocupado(`parcela-${p.id}`)}
                  onClick={() => enviar(`parcela-${p.id}`, () => alternarParcela(p))}
                >
                  {p.status === 'FATURADA' ? 'Reabrir' : 'Marcar faturada'}
                </button>
              )}
              {podeExcluir && (
                <button
                  type="button"
                  title="Remover parcela"
                  onClick={() => removerParcela(p.id)}
                  style={{
                    border: 'none',
                    background: 'transparent',
                    cursor: 'pointer',
                    color: 'hsl(var(--danger))',
                  }}
                >
                  <Trash2 size={14} />
                </button>
              )}
            </span>
          </div>
        ))}
        {podeEscrever && aprovado && (
          <>
            <div
              style={{
                display: 'grid',
                gridTemplateColumns: '1fr 1fr 2fr auto',
                gap: 8,
                marginTop: 12,
                alignItems: 'end',
              }}
            >
              <input
                className="tauze-input"
                type="date"
                value={novaParc.data}
                onChange={(e) => setNovaParc({ ...novaParc, data: e.target.value })}
              />
              <CampoMoeda
                className="tauze-input"
                min="0"
                placeholder={`Valor (${simbolo})`}
                value={novaParc.valor}
                onChange={(e) => setNovaParc({ ...novaParc, valor: e.target.value })}
              />
              <input
                className="tauze-input"
                type="text"
                placeholder="Observação (opcional)"
                value={novaParc.obs}
                onChange={(e) => setNovaParc({ ...novaParc, obs: e.target.value })}
              />
              <button
                type="button"
                className="glass-btn secondary"
                disabled={ocupado('parcela')}
                onClick={() => enviar('parcela', adicionarParcela)}
              >
                <Plus size={14} /> {ocupado('parcela') ? 'Gravando...' : 'Programar'}
              </button>
            </div>
            {valorContrato > 0 && (
              <div
                style={{
                  display: 'flex',
                  gap: 8,
                  marginTop: 8,
                  alignItems: 'center',
                  fontSize: 12,
                }}
              >
                <CampoNumero
                  casas={0}
                  className="tauze-input"
                  style={{ maxWidth: 110 }}
                  min="1"
                  max="60"
                  placeholder="Nº parcelas"
                  value={nParcelas}
                  onChange={(e) => setNParcelas(e.target.value)}
                />
                <button
                  type="button"
                  className="glass-btn secondary"
                  disabled={ocupado('parcela')}
                  onClick={() => enviar('parcela', gerarParcelas)}
                >
                  Dividir o saldo sem data, mensal, a partir da data acima
                </button>
              </div>
            )}
          </>
        )}
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <h4 className="tauze-section-title">Barter: contrapartida em espécie</h4>
        </div>
        <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
          Quando o cliente paga com produtos (milho, ração, bezerro). Ao receber, o item entra no
          estoque pelo valor de referência combinado.
        </p>
        {valorContrato > 0 && (
          <div
            style={{ display: 'flex', gap: 24, flexWrap: 'wrap', fontWeight: 700, fontSize: 13 }}
          >
            <span>
              Contrato: {simbolo} {num(valorContrato)}
            </span>
            <span>Contrapartida combinada: R$ {num(valorBarterAtivo)}</span>
            <span>Recebida: R$ {num(valorBarterRecebido)}</span>
            <span
              style={{
                color:
                  emReais && Math.abs(valorContrato - valorBarterAtivo) < 0.01
                    ? 'hsl(var(--success))'
                    : 'hsl(var(--text-muted))',
              }}
            >
              {!emReais
                ? 'Contrato em dólar: a diferença em dinheiro depende do câmbio'
                : valorBarterAtivo > valorContrato
                  ? `Excede o contrato em R$ ${num(valorBarterAtivo - valorContrato)}`
                  : `A pagar em dinheiro: R$ ${num(valorContrato - valorBarterAtivo)}`}
            </span>
          </div>
        )}
        {barter.map((b) => (
          <div
            key={b.id}
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              fontSize: 12,
              padding: '4px 0',
              gap: 8,
            }}
          >
            <span>
              {b.descricao} • {num(b.quantidade, 2)} {b.unidade} a R$ {num(b.valor_unitario)} = R${' '}
              {num(Number(b.quantidade) * Number(b.valor_unitario))}
              {b.data_prevista ? ` • previsto ${formatDateBR(b.data_prevista)}` : ''} •{' '}
              {b.status === 'RECEBIDO'
                ? 'recebida'
                : b.status === 'CANCELADO'
                  ? 'cancelada'
                  : 'pendente'}
            </span>
            <span style={{ display: 'flex', gap: 8 }}>
              {podeEscrever && b.status === 'PENDENTE' && (
                <button
                  type="button"
                  className="glass-btn secondary"
                  disabled={ocupado(`receber-${b.id}`)}
                  onClick={() => enviar(`receber-${b.id}`, () => receberBarter(b))}
                >
                  Receber
                </button>
              )}
              {podeExcluir && b.status !== 'RECEBIDO' && (
                <button
                  type="button"
                  title="Remover"
                  onClick={() => removerBarter(b)}
                  style={{
                    border: 'none',
                    background: 'transparent',
                    cursor: 'pointer',
                    color: 'hsl(var(--danger))',
                  }}
                >
                  <Trash2 size={14} />
                </button>
              )}
            </span>
          </div>
        ))}
        {podeEscrever && barter.some((b) => b.status === 'PENDENTE' && b.produto_id) && (
          <select
            className="tauze-input"
            style={{ maxWidth: 260, marginTop: 8 }}
            value={depositoRecebe}
            onChange={(e) => setDepositoRecebe(e.target.value)}
          >
            <option value="">Depósito de recebimento…</option>
            {depositos.map((d) => (
              <option key={d.id} value={d.id}>
                {d.nome}
              </option>
            ))}
          </select>
        )}
        {podeEscrever && aprovado && (
          <div
            style={{
              display: 'grid',
              gridTemplateColumns: '2fr 2fr 1fr 1fr 1fr 1fr auto',
              gap: 8,
              marginTop: 12,
              alignItems: 'end',
            }}
          >
            <select
              className="tauze-input"
              value={novoBarter.produto_id}
              onChange={(e) => {
                const p = produtos.find((x) => x.id === e.target.value);
                setNovoBarter({
                  ...novoBarter,
                  produto_id: e.target.value,
                  unidade: p?.unidade || novoBarter.unidade,
                });
              }}
            >
              <option value="">Produto do estoque (opcional)</option>
              {produtos.map((p) => (
                <option key={p.id} value={p.id}>
                  {p.nome}
                </option>
              ))}
            </select>
            <input
              className="tauze-input"
              type="text"
              placeholder="Descrição (se não for do estoque)"
              value={novoBarter.descricao}
              onChange={(e) => setNovoBarter({ ...novoBarter, descricao: e.target.value })}
            />
            <CampoNumero
              casas={4}
              milharComPonto
              className="tauze-input"
              min="0"
              placeholder="Qtd"
              value={novoBarter.quantidade}
              onChange={(e) => setNovoBarter({ ...novoBarter, quantidade: e.target.value })}
            />
            <input
              className="tauze-input"
              type="text"
              placeholder="Un."
              value={novoBarter.unidade}
              onChange={(e) => setNovoBarter({ ...novoBarter, unidade: e.target.value })}
            />
            <CampoNumero
              casas={4}
              casasMinimas={2}
              milharComPonto
              className="tauze-input"
              min="0"
              placeholder="R$ ref./un."
              value={novoBarter.valor_unitario}
              onChange={(e) => setNovoBarter({ ...novoBarter, valor_unitario: e.target.value })}
            />
            <input
              className="tauze-input"
              type="date"
              value={novoBarter.data}
              onChange={(e) => setNovoBarter({ ...novoBarter, data: e.target.value })}
            />
            <button
              type="button"
              className="glass-btn secondary"
              disabled={ocupado('barter')}
              onClick={() => enviar('barter', adicionarBarter)}
            >
              <Plus size={14} /> Combinar
            </button>
          </div>
        )}
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <h4 className="tauze-section-title">Hedge: proteção de preço do contrato</h4>
        </div>
        <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
          Controle interno das operações de proteção feitas para este contrato (futuro, NDF, opção,
          termo). Não envia ordem à bolsa nem à corretora. O resultado é medido contra o preço de
          AJUSTE do contrato futuro (informe o do dia), não contra o físico à vista: resultado =
          (preço travado − ajuste) × arrobas − custos. A cotação {fonte.rotuloCurto} do boi abaixo é
          só referência.
        </p>
        <div style={{ display: 'flex', gap: 24, flexWrap: 'wrap', fontWeight: 700, fontSize: 13 }}>
          <span>Protegido: {num(hedgeAberto, 0)} @</span>
          {arrobasContrato !== null && arrobasContrato > 0 ? (
            <span>
              Cobertura: {num((hedgeAberto / arrobasContrato) * 100, 0)}% de{' '}
              {num(arrobasContrato, 0)} @ do contrato
            </span>
          ) : (
            <span>Cobertura: volume do contrato não convertível em @</span>
          )}
          {arrobasContrato !== null && arrobasContrato > 0 && hedgeAberto > arrobasContrato && (
            <span style={{ color: 'hsl(var(--danger))' }}>
              Protegido {num(hedgeAberto - arrobasContrato, 0)} @ além do volume do contrato
            </span>
          )}
          {cobertura && (
            <span>
              {concordar(
                `${cobertura.contratos} contrato(s) de ${num(tamanhoCfg, 0)} @ cobrem ${num(cobertura.cobertas, 0)} @${cobertura.descobertas > 0 ? `; descoberto: ${num(cobertura.descobertas, 0)} @` : ''}`
              )}
            </span>
          )}
          <span>
            {fonte.coletaAtiva ? 'CEPEA' : 'Cotação'} boi:{' '}
            {cepea !== null ? `R$ ${num(cepea)}` : 'sem cotação'}
          </span>
        </div>
        {podeEscrever && (
          <div
            style={{ display: 'flex', gap: 8, alignItems: 'end', flexWrap: 'wrap', marginTop: 8 }}
          >
            <label style={{ fontSize: 11 }}>
              Tamanho do contrato (@)
              <CampoNumero
                className="tauze-input"
                style={{ width: 110, display: 'block' }}
                min="0"
                placeholder="spec. da B3"
                value={hedgeCfg.tamanho}
                onChange={(e) => setHedgeCfg({ ...hedgeCfg, tamanho: e.target.value })}
              />
            </label>
            <label style={{ fontSize: 11 }}>
              Base da praça (R$/@, com sinal)
              <CampoNumero
                className="tauze-input"
                style={{ width: 110, display: 'block' }}
                value={hedgeCfg.base}
                onChange={(e) => setHedgeCfg({ ...hedgeCfg, base: e.target.value })}
              />
            </label>
            <button
              type="button"
              className="glass-btn secondary"
              disabled={ocupado('config')}
              onClick={() => enviar('config', salvarConfigHedge)}
            >
              Salvar configuração
            </button>
          </div>
        )}
        {hedges.map((h) => {
          const res = resultadoHedge(h);
          return (
            <div
              key={h.id}
              style={{
                display: 'flex',
                justifyContent: 'space-between',
                alignItems: 'center',
                fontSize: 12,
                padding: '4px 0',
                gap: 8,
              }}
            >
              <span>
                {NOME_INSTRUMENTO[h.instrumento] || h.instrumento} • {num(h.quantidade_arroba, 0)} @
                a R$ {num(h.preco_travado)} • vence {formatDateBR(h.vencimento)}
                {h.corretora ? ` • ${h.corretora}` : ''} •{' '}
                {h.contratos_qtd
                  ? concordar(
                      ` • ${h.contratos_qtd} contrato(s) de ${num(h.tamanho_contrato_arroba, 0)} @`
                    )
                  : ''}
                {Number(h.custos) > 0 ? ` • custos R$ ${num(h.custos)}` : ''} •{' '}
                {descricaoSituacao(h)}
                {baseCfg !== 0 && (
                  <span>
                    {' '}
                    • físico esperado R${' '}
                    {num(precoLiquidoEsperado(Number(h.preco_travado), baseCfg))}/@ (base{' '}
                    {num(baseCfg)})
                  </span>
                )}
                {res === null && h.status !== 'ENCERRADA' && (
                  <strong style={{ color: 'hsl(var(--warning, 40 90% 50%))' }}>
                    {' '}
                    • informe o preço de ajuste para ver o resultado
                  </strong>
                )}
                {res !== null && (
                  <strong
                    style={{ color: res >= 0 ? 'hsl(var(--success))' : 'hsl(var(--danger))' }}
                  >
                    {' '}
                    • {h.status === 'ENCERRADA' ? 'resultado' : 'resultado estimado'} R$ {num(res)}
                  </strong>
                )}
              </span>
              <span style={{ display: 'flex', gap: 8, alignItems: 'center', flexWrap: 'wrap' }}>
                {podeEscrever && (
                  <AjustesHedgeNoFinanceiro
                    origem="CONTRATO"
                    paiId={h.id}
                    versao={`${h.preco_ajuste_atual ?? ''}-${h.status}`}
                  />
                )}
                {podeEscrever && h.status === 'ABERTA' && (
                  <>
                    <CampoMoeda
                      className="tauze-input"
                      style={{ width: 90 }}
                      min="0"
                      placeholder="Ajuste R$/@"
                      value={precoAjuste[h.id] || ''}
                      onChange={(e) => setPrecoAjuste({ ...precoAjuste, [h.id]: e.target.value })}
                    />
                    <button
                      type="button"
                      className="glass-btn secondary"
                      disabled={ocupado(`ajuste-${h.id}`)}
                      onClick={() => enviar(`ajuste-${h.id}`, () => registrarAjuste(h))}
                    >
                      Ajustar
                    </button>
                    <CampoMoeda
                      className="tauze-input"
                      style={{ width: 90 }}
                      min="0"
                      placeholder="R$/@ final"
                      value={precoEncerra[h.id] || ''}
                      onChange={(e) => setPrecoEncerra({ ...precoEncerra, [h.id]: e.target.value })}
                    />
                    <button
                      type="button"
                      className="glass-btn secondary"
                      disabled={ocupado(`hedge-${h.id}`)}
                      onClick={() => enviar(`hedge-${h.id}`, () => encerrarHedge(h))}
                    >
                      Encerrar
                    </button>
                  </>
                )}
                {podeExcluir && (
                  <button
                    type="button"
                    title="Remover"
                    onClick={() => removerHedge(h.id)}
                    style={{
                      border: 'none',
                      background: 'transparent',
                      cursor: 'pointer',
                      color: 'hsl(var(--danger))',
                    }}
                  >
                    <Trash2 size={14} />
                  </button>
                )}
              </span>
            </div>
          );
        })}
        {podeEscrever && aprovado && (
          <div
            style={{
              display: 'grid',
              gridTemplateColumns: '1.4fr 1fr 0.8fr 1fr 1fr 1fr 1.2fr auto',
              gap: 8,
              marginTop: 12,
              alignItems: 'end',
            }}
          >
            <select
              className="tauze-input"
              value={novoHedge.instrumento}
              onChange={(e) => setNovoHedge({ ...novoHedge, instrumento: e.target.value })}
            >
              {Object.entries(NOME_INSTRUMENTO).map(([k, v]) => (
                <option key={k} value={k}>
                  {v}
                </option>
              ))}
            </select>
            <input
              className="tauze-input"
              type="date"
              value={novoHedge.vencimento}
              onChange={(e) => setNovoHedge({ ...novoHedge, vencimento: e.target.value })}
            />
            <CampoNumero
              casas={0}
              className="tauze-input"
              min="0"
              placeholder="Nº contratos"
              title="Com o tamanho do contrato configurado, o volume em @ é calculado"
              value={novoHedge.contratos}
              onChange={(e) => setNovoHedge({ ...novoHedge, contratos: e.target.value })}
            />
            <CampoNumero
              casas={4}
              milharComPonto
              className="tauze-input"
              min="0"
              placeholder="Qtd (@)"
              disabled={qtdPorContratos !== null}
              value={qtdPorContratos !== null ? String(qtdPorContratos) : novoHedge.quantidade}
              onChange={(e) => setNovoHedge({ ...novoHedge, quantidade: e.target.value })}
            />
            <CampoMoeda
              className="tauze-input"
              min="0"
              placeholder="R$/@ travado"
              value={novoHedge.preco}
              onChange={(e) => setNovoHedge({ ...novoHedge, preco: e.target.value })}
            />
            <CampoMoeda
              className="tauze-input"
              min="0"
              placeholder="Custos (R$)"
              value={novoHedge.custos}
              onChange={(e) => setNovoHedge({ ...novoHedge, custos: e.target.value })}
            />
            <input
              className="tauze-input"
              type="text"
              placeholder="Corretora (opcional)"
              value={novoHedge.corretora}
              onChange={(e) => setNovoHedge({ ...novoHedge, corretora: e.target.value })}
            />
            <button
              type="button"
              className="glass-btn secondary"
              disabled={ocupado('hedge')}
              onClick={() => enviar('hedge', adicionarHedge)}
            >
              <Plus size={14} /> Registrar
            </button>
          </div>
        )}
      </section>
    </SidePanel>
  );
};

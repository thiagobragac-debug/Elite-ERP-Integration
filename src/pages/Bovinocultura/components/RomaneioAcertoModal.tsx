import { temAbate } from '../../../constants/especies';
import { KG_VIVO_POR_ARROBA } from '../../../constants/livestock';
import { lerTudo } from '../../../utils/supabasePaging';
import { concordar } from '../../../lib/concordar';
import React, { useEffect, useMemo, useState } from 'react';
import ReactDOM from 'react-dom';
import { useQuery } from '@tanstack/react-query';
import { HandCoins, Plus, Trash2 } from 'lucide-react';
import toast from 'react-hot-toast';
import { useConfigFiscal } from '../../../hooks/useConfigFiscal';
import { supabase } from '../../../lib/supabase';
import { valorNaMoeda } from '../../../utils/contratoObjeto';
import { AvisoCustoOrigem } from './AvisoCustoOrigem';
import { useTenant } from '../../../contexts/TenantContext';
import { TIPO_DESTINO_LABEL, formatarDataBR } from '../../../utils/romaneio';
import {
  nomeDaBase,
  nomeDoPreco,
  basesDoAcerto,
  BASE_FUNRURAL_LABEL,
  PRECO_ACERTO_LABEL,
  baseDoFunrural,
  calcularAcerto,
  funruralDoPercentual,
  parseValorBR,
  type BaseAcerto,
} from '../../../utils/acertoRomaneio';
import { CampoNumero } from '../../../components/Form/CampoNumero';

/** Payload de public.registrar_acerto_romaneio (p_acerto). */
export interface DadosAcerto {
  base: BaseAcerto;
  data_acerto: string;
  data_vencimento: string | null;
  preco: number | null;
  peso_carcaca_kg: number | null;
  peso_vivo_kg: number | null;
  valor_bruto: number | null;
  bonificacoes: number;
  descontos: number;
  funrural: number;
  funrural_pct: number | null;
  observacao: string | null;
  /** Entrada + N parcelas do acerto (FIN-08). Sem isto, o título é único. */
  parcelas?: {
    entrada: number;
    parcelas: number;
    primeiro_vencimento: string;
    intervalo_dias: number;
  } | null;
  /** Comissão do corretor (FIN-03): não vai na RPC do acerto, é gravada logo depois. */
  comissao?: {
    comissionado_id: string;
    percentual: number;
    base: 'BRUTO' | 'LIQUIDO';
    modo: 'NA_EMISSAO' | 'PROPORCIONAL';
  } | null;
  /** Base sobre a qual o Funrural foi calculado (VIVO-09); só vai quando o % foi usado. */
  funrural_base?: number | null;
  /** Base CATEGORIA. */
  categorias?: {
    categoria: string;
    cabecas: number;
    peso_carcaca_kg: number;
    preco_arroba: number;
  }[];
  /** Base ANIMAL. */
  animais?: {
    animal_id: string;
    peso_carcaca_kg: number;
    preco_arroba: number;
    acabamento?: string;
    denticao?: string;
    desconto?: number;
  }[];
  /** Bonificações e descontos em linhas nomeadas (substituem os totais). */
  ajustes?: { tipo: 'BONIFICACAO' | 'DESCONTO'; descricao: string; valor: number }[];
  /** Cabeças que o frigorífico informou (quando difere das que chegaram, exige motivo). */
  cabecas_abatidas?: number | null;
  divergencia_motivo?: string | null;
  /** VEN-02: contrato a termo que esta venda cumpre (null desfaz o vínculo). */
  contrato_id?: string | null;
}

interface ContratoDoAcerto {
  id: string;
  numero: string | null;
  unidade: string;
  preco: number | null;
  quantidade: number | null;
  entregue: number;
  falta_fixar: boolean;
  em_dolar?: boolean;
}

interface AnimalCarga {
  id: string;
  brinco: string;
  categoria: string;
  pesoEmbarque: number;
}
const NOME_AJUSTE_CONTRATO = 'Rendimento abaixo do contrato';

interface AjusteLinha {
  tipo: 'BONIFICACAO' | 'DESCONTO';
  descricao: string;
  valor: string;
}

interface RomaneioAcertoModalProps {
  romaneio: any;
  saving?: boolean;
  onClose: () => void;
  onConfirm: (dados: DadosAcerto) => void;
}

const STATUS_FINAL: Record<string, string> = { ABATE: 'ABATIDO', VENDA: 'VENDIDO' };

const hojeISO = () => {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

const brl = (v: number) =>
  new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' }).format(v);
const num = (v: number, casas = 1) =>
  v.toLocaleString('pt-BR', { minimumFractionDigits: casas, maximumFractionDigits: casas });
const paraCampo = (v: unknown): string =>
  v === null || v === undefined || v === '' ? '' : String(v).replace('.', ',');

/**
 * Acerto de venda/abate: o que o comprador de fato pagou. Recalcula a conta a receber e o valor
 * de venda de cada animal. Pode ser refeito enquanto o título estiver pendente.
 */
export const RomaneioAcertoModal: React.FC<RomaneioAcertoModalProps> = ({
  romaneio,
  saving = false,
  onClose,
  onConfirm,
}) => {
  const jaAcertado = !!romaneio.acerto_data;
  const [base, setBase] = useState<BaseAcerto>(
    (romaneio.acerto_base as BaseAcerto) ||
      (romaneio.tipo_destino === 'ABATE' && temAbate(romaneio.especie_id) ? 'CARCACA' : 'PESO_VIVO')
  );
  const [data, setData] = useState<string>(romaneio.acerto_data || hojeISO());
  const [vencimento, setVencimento] = useState<string>(romaneio.acerto_vencimento || '');
  const [carcaca, setCarcaca] = useState(paraCampo(romaneio.peso_carcaca_kg));
  const [pesoVivo, setPesoVivo] = useState(
    paraCampo(romaneio.peso_vivo_acerto_kg ?? romaneio.peso_chegada_kg)
  );
  const [preco, setPreco] = useState(
    paraCampo(
      romaneio.preco_acerto ??
        (romaneio.tipo_destino === 'ABATE' ? romaneio.preco_por_arroba : null)
    )
  );
  const [valorBruto, setValorBruto] = useState(
    paraCampo(romaneio.acerto_base === 'VALOR' ? romaneio.valor_bruto : null)
  );
  const [bonificacoes, setBonificacoes] = useState(paraCampo(romaneio.valor_bonificacoes || null));
  const [descontos, setDescontos] = useState(paraCampo(romaneio.valor_descontos || null));
  const [funruralPct, setFunruralPct] = useState(paraCampo(romaneio.funrural_pct));
  const [funrural, setFunrural] = useState(paraCampo(romaneio.valor_funrural || null));
  const [obs, setObs] = useState<string>(romaneio.acerto_observacao || '');
  // FIN-08: entrada + parcelas.
  const [parcelar, setParcelar] = useState(false);
  const [entradaTxt, setEntradaTxt] = useState('');
  const [nParcelas, setNParcelas] = useState('3');
  const [primeiroVenc, setPrimeiroVenc] = useState('');
  const [intervaloDias, setIntervaloDias] = useState('30');
  const { activeTenantId } = useTenant();
  const [comissionadoId, setComissionadoId] = useState<string>(romaneio.comissionado_id || '');
  const [comissaoPct, setComissaoPct] = useState<string>(paraCampo(romaneio.comissao_percentual));
  const [comissaoBase, setComissaoBase] = useState<'BRUTO' | 'LIQUIDO'>(
    romaneio.comissao_base === 'BRUTO' ? 'BRUTO' : 'LIQUIDO'
  );
  const [comissaoModo, setComissaoModo] = useState<'NA_EMISSAO' | 'PROPORCIONAL'>(
    romaneio.comissao_modo === 'NA_EMISSAO' ? 'NA_EMISSAO' : 'PROPORCIONAL'
  );
  // FIN-04: contrato do pedido ligado a este romaneio (rendimento mínimo de carcaça).
  const { data: contratoRend } = useQuery({
    queryKey: ['contrato_rendimento_romaneio', romaneio.id],
    enabled: !!activeTenantId && !!romaneio.id,
    staleTime: 60_000,
    queryFn: async () => {
      const { data: ped } = await supabase
        .from('pedidos_venda')
        .select('contrato_id')
        .eq('tenant_id', activeTenantId)
        .eq('romaneio_id', romaneio.id)
        .not('contrato_id', 'is', null)
        .limit(1)
        .maybeSingle();
      if (!ped?.contrato_id) {
        return null;
      }
      const { data: c } = await supabase
        .from('contratos')
        .select('numero_contrato, rendimento_minimo_pct')
        .eq('id', ped.contrato_id)
        .maybeSingle();
      const min = Number(c?.rendimento_minimo_pct) || 0;
      return min > 0 ? { numero: c?.numero_contrato as string | null, minimo: min } : null;
    },
  });
  // VEN-02: contratos ativos do comprador, com o preço combinado ou a média das fixações
  const [contratoId, setContratoId] = useState<string>(romaneio.contrato_id || '');
  const { data: contratos = [] } = useQuery({
    queryKey: ['contratos_para_acerto', romaneio.id],
    enabled: !!activeTenantId && !!romaneio.id,
    staleTime: 60_000,
    retry: false,
    queryFn: async () => {
      const { data: rows, error } = await supabase.rpc('contratos_para_acerto', {
        p_romaneio: romaneio.id,
      });
      if (error) {
        throw error;
      }
      const lista = (rows || []) as ContratoDoAcerto[];
      if (lista.length === 0) {
        return lista;
      }
      // o acerto é em reais: o preço de um contrato em dólar não pode entrar como se fosse real
      const { data: emDolar, error: erroMoeda } = await supabase
        .from('contratos')
        .select('id')
        .eq('moeda', 'USD')
        .in(
          'id',
          lista.map((c) => c.id)
        );
      if (erroMoeda) {
        throw erroMoeda;
      }
      const dolar = new Set((emDolar || []).map((c) => c.id));
      return lista.map((c) => ({ ...c, em_dolar: dolar.has(c.id) }));
    },
  });
  const contratoEscolhido = contratos.find((c) => c.id === contratoId) || null;
  const escolherContrato = (id: string) => {
    setContratoId(id);
    const c = contratos.find((x) => x.id === id);
    if (!c || !(Number(c.preco) > 0)) {
      return;
    }
    if (c.em_dolar) {
      toast(
        `Contrato em dólar (${valorNaMoeda(Number(c.preco), 'USD')}/${c.unidade}): informe o preço já convertido em reais.`
      );
      return;
    }
    // o preço do contrato só entra na forma de pagamento em que ele foi combinado
    const baseDoContrato: BaseAcerto =
      c.unidade === '@' ? 'CARCACA' : c.unidade === 'kg' ? 'PESO_VIVO' : 'CABECA';
    if (c.unidade === '@' && (base === 'CATEGORIA' || base === 'ANIMAL')) {
      setPrecoPadrao(paraCampo(c.preco));
      return;
    }
    setBase(baseDoContrato);
    setPreco(paraCampo(c.preco));
  };
  const { data: corretores = [] } = useQuery({
    queryKey: ['parceiros_comissionado', activeTenantId],
    enabled: !!activeTenantId,
    staleTime: 60_000,
    queryFn: async () => {
      const { data: rows, error } = await lerTudo<any>(
        supabase
          .from('parceiros')
          .select('id, nome')
          .eq('tenant_id', activeTenantId)
          .order('nome')
          .order('id')
      );
      if (error) {
        throw error;
      }
      return (rows || []) as { id: string; nome: string }[];
    },
  });
  // quem compra não recebe comissão da própria compra
  const corretoresPossiveis = corretores.filter((c) => c.nome !== romaneio.comprador);
  const { config: configFiscal } = useConfigFiscal();
  const baseFunrural = configFiscal?.funrural_venda_base || 'BRUTO_BONIF';
  // PCT-18 (ROM-04): acerto por categoria / por animal, ajustes nomeados e divergência de cabeças
  const [catCab, setCatCab] = useState<Record<string, string>>({});
  const [catKg, setCatKg] = useState<Record<string, string>>({});
  const [catPreco, setCatPreco] = useState<Record<string, string>>({});
  const [aniKg, setAniKg] = useState<Record<string, string>>({});
  const [aniPreco, setAniPreco] = useState<Record<string, string>>({});
  const [aniDesc, setAniDesc] = useState<Record<string, string>>({});
  const [aniAcab, setAniAcab] = useState<Record<string, string>>({});
  const [aniCondKg, setAniCondKg] = useState<Record<string, string>>({});
  const [aniCondMot, setAniCondMot] = useState<Record<string, string>>({});
  const [aniDent, setAniDent] = useState<Record<string, string>>({});
  const [precoPadrao, setPrecoPadrao] = useState('');
  const [colar, setColar] = useState('');
  const [ajustes, setAjustes] = useState<AjusteLinha[]>([]);
  const [cabecasAbatidas, setCabecasAbatidas] = useState('');
  const [motivoDiv, setMotivoDiv] = useState<string>(romaneio.divergencia_motivo || '');

  const statusFinal = STATUS_FINAL[romaneio.tipo_destino] || 'ABATIDO';

  // Animais que chegaram vivos e o peso de embarque deles (base do rendimento e do rateio).
  const { data: carga, isLoading } = useQuery({
    queryKey: ['romaneio_acerto_carga', romaneio.id],
    staleTime: 60 * 1000,
    queryFn: async () => {
      const { data: rows, error } = await supabase
        .from('romaneios_animais')
        .select(
          'animal_id, peso_embarque, peso_carcaca_kg, preco_arroba, desconto, classificacao, animais(status, brinco, categoria)'
        )
        .eq('romaneio_id', romaneio.id);
      if (error) {
        throw error;
      }
      const vivos = (rows || []).filter((r: any) => r.animais?.status === statusFinal);
      const lista: AnimalCarga[] = vivos
        .map((r: any) => ({
          id: r.animal_id as string,
          brinco: String(r.animais?.brinco ?? ''),
          categoria: String(r.animais?.categoria || 'Sem categoria'),
          pesoEmbarque: Number(r.peso_embarque || 0),
        }))
        .sort((a, b) => a.brinco.localeCompare(b.brinco, 'pt-BR', { numeric: true }));
      const todosComPeso = vivos.length > 0 && vivos.every((r: any) => Number(r.peso_embarque) > 0);
      return {
        lista,
        anteriores: vivos as any[],
        animais: vivos.length,
        pesoEmbarqueKg: todosComPeso
          ? vivos.reduce((s: number, r: any) => s + Number(r.peso_embarque || 0), 0)
          : 0,
      };
    },
  });

  useEffect(() => {
    const aoTeclar = (e: KeyboardEvent) => {
      if (e.key === 'Escape' && !saving) {
        onClose();
      }
    };
    document.addEventListener('keydown', aoTeclar);
    return () => document.removeEventListener('keydown', aoTeclar);
  }, [saving, onClose]);

  // Romaneio antigo sem a lista de animais: usa a quantidade do cabeçalho menos os mortos.
  const animais =
    carga && carga.animais > 0
      ? carga.animais
      : Math.max(Number(romaneio.animais_qtd || 0) - Number(romaneio.mortos_qtd || 0), 0);
  const pesoEmbarqueKg = carga?.pesoEmbarqueKg || 0;

  const precoNum = parseValorBR(preco);
  const carcacaNum = parseValorBR(carcaca);
  const pesoVivoNum = parseValorBR(pesoVivo);
  const valorBrutoNum = parseValorBR(valorBruto);
  const lista = useMemo(() => carga?.lista ?? [], [carga]);
  const categoriasBase = useMemo(() => {
    const m = new Map<string, { categoria: string; cabecas: number; pesoEmbarque: number }>();
    for (const an of lista) {
      const c = m.get(an.categoria) || { categoria: an.categoria, cabecas: 0, pesoEmbarque: 0 };
      c.cabecas += 1;
      c.pesoEmbarque += an.pesoEmbarque;
      m.set(an.categoria, c);
    }
    return [...m.values()];
  }, [lista]);

  // Refazer o acerto: traz de volta o que foi gravado (categorias, ajustes e dados por animal).
  const { data: anteriores } = useQuery({
    queryKey: ['romaneio_acerto_anterior', romaneio.id, romaneio.acerto_em],
    enabled: jaAcertado,
    staleTime: 0,
    queryFn: async () => {
      const [cats, ajs] = await Promise.all([
        supabase
          .from('romaneio_acerto_categorias')
          .select('categoria, cabecas, peso_carcaca_kg, preco_arroba')
          .eq('romaneio_id', romaneio.id),
        supabase
          .from('romaneio_acerto_ajustes')
          .select('tipo, descricao, valor')
          .eq('romaneio_id', romaneio.id)
          .order('created_at'),
      ]);
      return { cats: cats.data || [], ajs: ajs.data || [] };
    },
  });
  const [preenchido, setPreenchido] = useState(false);
  useEffect(() => {
    if (preenchido || !carga || (jaAcertado && !anteriores)) {
      return;
    }
    queueMicrotask(() => {
      setPreenchido(true);
      const txt = (v: unknown) =>
        v === null || v === undefined ? '' : String(v).replace('.', ',');
      if (romaneio.acerto_base === 'CATEGORIA' && anteriores) {
        setCatCab(
          Object.fromEntries(anteriores.cats.map((c: any) => [c.categoria, txt(c.cabecas)]))
        );
        setCatKg(
          Object.fromEntries(anteriores.cats.map((c: any) => [c.categoria, txt(c.peso_carcaca_kg)]))
        );
        setCatPreco(
          Object.fromEntries(anteriores.cats.map((c: any) => [c.categoria, txt(c.preco_arroba)]))
        );
      }
      if (romaneio.acerto_base === 'ANIMAL') {
        const rows = carga.anteriores as any[];
        setAniKg(Object.fromEntries(rows.map((r) => [r.animal_id, txt(r.peso_carcaca_kg)])));
        setAniPreco(Object.fromEntries(rows.map((r) => [r.animal_id, txt(r.preco_arroba)])));
        setAniDesc(Object.fromEntries(rows.map((r) => [r.animal_id, txt(r.desconto)])));
        setAniCondKg(
          Object.fromEntries(rows.map((r) => [r.animal_id, txt(r.classificacao?.condenado_kg)]))
        );
        setAniCondMot(
          Object.fromEntries(
            rows.map((r) => [r.animal_id, r.classificacao?.condenado_motivo ?? ''])
          )
        );
        setAniAcab(
          Object.fromEntries(rows.map((r) => [r.animal_id, r.classificacao?.acabamento ?? '']))
        );
        setAniDent(
          Object.fromEntries(rows.map((r) => [r.animal_id, r.classificacao?.denticao ?? '']))
        );
      }
      if (anteriores && anteriores.ajs.length > 0) {
        setAjustes(
          anteriores.ajs.map((x: any) => ({
            tipo: x.tipo,
            descricao: x.descricao,
            valor: txt(x.valor),
          }))
        );
      }
      if (romaneio.cabecas_abatidas != null) {
        setCabecasAbatidas(String(romaneio.cabecas_abatidas));
      }
    });
  }, [preenchido, carga, anteriores, jaAcertado, romaneio]);

  const catLinhas = categoriasBase.map((c) => ({
    categoria: c.categoria,
    cabecas: parseInt(catCab[c.categoria] ?? String(c.cabecas), 10) || 0,
    pesoCarcacaKg: parseValorBR(catKg[c.categoria]),
    precoArroba: parseValorBR(catPreco[c.categoria]),
  }));
  const precoPadraoNum = parseValorBR(precoPadrao);
  const aniLinhas = lista.map((an) => ({
    pesoEmbarqueKg: an.pesoEmbarque,
    pesoCarcacaKg: parseValorBR(aniKg[an.id]),
    precoArroba: parseValorBR(aniPreco[an.id]) ?? precoPadraoNum,
    descontoProprio: parseValorBR(aniDesc[an.id]),
  }));

  const somaAjustes = (tipo: AjusteLinha['tipo']) =>
    ajustes.filter((x) => x.tipo === tipo).reduce((t, x) => t + (parseValorBR(x.valor) ?? 0), 0);
  const bonificacoesNum =
    ajustes.length > 0 ? somaAjustes('BONIFICACAO') : (parseValorBR(bonificacoes) ?? 0);
  const descontosNum =
    ajustes.length > 0 ? somaAjustes('DESCONTO') : (parseValorBR(descontos) ?? 0);
  const funruralPctNum = parseValorBR(funruralPct);
  const funruralManual = parseValorBR(funrural) ?? 0;

  const entradaBase = {
    base,
    especieId: romaneio.especie_id,
    animais,
    pesoEmbarqueKg,
    pesoCarcacaKg: carcacaNum,
    pesoVivoKg: pesoVivoNum,
    preco: precoNum,
    valorBruto: valorBrutoNum,
    bonificacoes: bonificacoesNum,
    descontos: descontosNum,
    categorias: catLinhas,
    linhasAnimal: aniLinhas,
  };
  // 1ª passada sem Funrural: dá o bruto, bonificações e descontos que formam a base (VIVO-09).
  const semFunrural = calcularAcerto({ ...entradaBase, funrural: 0 });
  const baseFunruralValor = baseDoFunrural(
    semFunrural.bruto,
    semFunrural.bonificacoes,
    semFunrural.descontos,
    baseFunrural
  );
  const usaPct = funruralPctNum !== null && funruralPctNum > 0;
  const funruralNum = usaPct
    ? funruralDoPercentual(baseFunruralValor, funruralPctNum)
    : funruralManual;
  const resultado = calcularAcerto({ ...entradaBase, funrural: funruralNum });

  // Divergência entre as cabeças que chegaram e as que o frigorífico informou
  const cabecasInformadas =
    base === 'CATEGORIA'
      ? resultado.cabecasInformadas
      : base === 'ANIMAL'
        ? null
        : cabecasAbatidas.trim() === ''
          ? null
          : parseInt(cabecasAbatidas, 10) || 0;
  const divergente = cabecasInformadas !== null && cabecasInformadas !== animais;
  const motivoOk = !divergente || motivoDiv.trim().length >= 5;

  const aoMudarFunruralPct = (texto: string) => {
    setFunruralPct(texto);
    const pct = parseValorBR(texto);
    if (pct !== null && pct > 0) {
      setFunrural('');
    }
  };

  const colarPlanilha = () => {
    // "brinco;kg de carcaça;preço" (ou tabulação) — uma linha por animal, como vem da planilha do frigorífico
    const porBrinco = new Map(lista.map((an) => [an.brinco.trim().toLowerCase(), an.id]));
    const kg: Record<string, string> = { ...aniKg };
    const pr: Record<string, string> = { ...aniPreco };
    let casou = 0;
    for (const linha of colar.split(/\r?\n/)) {
      const [brinco, k, pr1] = linha.split(/[;\t]/).map((x) => x.trim());
      const id = porBrinco.get((brinco || '').toLowerCase());
      if (id && k) {
        kg[id] = k;
        if (pr1) {
          pr[id] = pr1;
        }
        casou += 1;
      }
    }
    setAniKg(kg);
    setAniPreco(pr);
    setColar(casou > 0 ? '' : colar);
  };

  const dataChegada = String(romaneio.data_chegada || '').slice(0, 10);
  const dataEmbarque = String(romaneio.data || '').slice(0, 10);
  const dataValida = !!data && data <= hojeISO() && (!dataChegada || data >= dataChegada);
  const vencimentoValido = !vencimento || !dataEmbarque || vencimento >= dataEmbarque;
  const pctValido = funruralPctNum === null || (funruralPctNum >= 0 && funruralPctNum <= 10);
  const abaixoContrato =
    contratoRend &&
    resultado.rendimentoPct !== null &&
    resultado.rendimentoPct < contratoRend.minimo
      ? {
          pontos: contratoRend.minimo - resultado.rendimentoPct,
          // valor que o comprador deixa de pagar se a @ for medida pelo rendimento do contrato
          desconto:
            Math.round(
              resultado.bruto *
                (contratoRend.minimo / Math.max(resultado.rendimentoPct, 0.01) - 1) *
                100
            ) / 100,
        }
      : null;
  const descontoContratoAplicado = ajustes.some((x) => x.descricao === NOME_AJUSTE_CONTRATO);
  const erro =
    (!dataValida && 'A data do acerto não pode ser futura nem anterior à chegada.') ||
    (!vencimentoValido && 'O vencimento não pode ser anterior ao embarque.') ||
    (!pctValido && 'Percentual de Funrural/Senar inválido (0 a 10%).') ||
    (animais <= 0 && !isLoading && 'Este romaneio não tem animais vivos para acertar.') ||
    resultado.erro ||
    (!motivoOk && 'Explique a diferença de cabeças (mínimo 5 letras).') ||
    (abaixoContrato &&
      !descontoContratoAplicado &&
      obs.trim().length < 10 &&
      'Rendimento abaixo do contrato: aplique o desconto sugerido ou explique o motivo em Observações.') ||
    (ajustes.some((x) => !x.descricao.trim() || !(parseValorBR(x.valor) ?? 0)) &&
      'Cada bonificação ou desconto precisa de descrição e valor.');
  const valido = !erro && !isLoading && obs.length <= 500;

  const estimado = Number(romaneio.valor_estimado || 0);
  const diferenca = resultado.liquido - estimado;

  const rotulo: React.CSSProperties = {
    fontSize: '12px',
    fontWeight: 700,
    color: 'hsl(var(--text-main))',
  };
  const ajuda: React.CSSProperties = { fontSize: '11px', color: 'hsl(var(--text-muted))' };
  const campo: React.CSSProperties = { display: 'flex', flexDirection: 'column', gap: '4px' };
  const duasColunas: React.CSSProperties = {
    display: 'grid',
    gridTemplateColumns: 'repeat(auto-fit, minmax(190px, 1fr))',
    gap: '12px',
  };
  const linhaResumo: React.CSSProperties = {
    display: 'flex',
    justifyContent: 'space-between',
    gap: '12px',
    fontSize: '13px',
  };

  const entradaNum = parseValorBR(entradaTxt) ?? 0;
  const nParcelasNum = Math.max(1, Math.min(60, Math.floor(Number(nParcelas) || 1)));
  const intervaloNum = Math.max(1, Math.min(365, Math.floor(Number(intervaloDias) || 30)));
  const erroParcelas = !parcelar
    ? null
    : entradaNum < 0
      ? 'A entrada não pode ser negativa.'
      : entradaNum >= resultado.liquido
        ? 'A entrada deve ser menor que o valor líquido do acerto.'
        : !primeiroVenc
          ? 'Informe o vencimento da primeira parcela.'
          : primeiroVenc < data
            ? 'O primeiro vencimento não pode ser anterior à data do acerto.'
            : null;
  const montarPrevia = () => {
    if (!parcelar || erroParcelas || resultado.liquido <= 0) {
      return [] as { rotulo: string; valor: number; venc: string }[];
    }
    const resta = Math.round((resultado.liquido - entradaNum) * 100) / 100;
    const linhas: { rotulo: string; valor: number; venc: string }[] = [];
    if (entradaNum > 0) {
      linhas.push({ rotulo: 'Entrada', valor: entradaNum, venc: data });
    }
    let acum = 0;
    for (let i = 0; i < nParcelasNum; i++) {
      const v =
        i === nParcelasNum - 1
          ? Math.round((resta - acum) * 100) / 100
          : Math.round((resta / nParcelasNum) * 100) / 100;
      acum += v;
      const d = new Date(`${primeiroVenc}T12:00:00`);
      d.setDate(d.getDate() + i * intervaloNum);
      linhas.push({
        rotulo: `Parcela ${i + 1}/${nParcelasNum}`,
        valor: v,
        venc: d.toISOString().slice(0, 10),
      });
    }
    return linhas;
  };
  const previaParcelas = montarPrevia();

  const confirmar = () => {
    if (erroParcelas) {
      toast.error(erroParcelas);
      return;
    }
    onConfirm({
      base,
      data_acerto: data,
      data_vencimento: vencimento || null,
      preco: base === 'VALOR' || base === 'CATEGORIA' || base === 'ANIMAL' ? null : precoNum,
      peso_carcaca_kg: base === 'CARCACA' ? carcacaNum : null,
      peso_vivo_kg: base === 'PESO_VIVO' ? pesoVivoNum : null,
      valor_bruto: base === 'VALOR' ? valorBrutoNum : null,
      bonificacoes: bonificacoesNum,
      descontos: descontosNum,
      funrural: funruralNum,
      funrural_pct: funruralPctNum,
      observacao: obs.trim() || null,
      parcelas:
        parcelar && (entradaNum > 0 || nParcelasNum > 1)
          ? {
              entrada: entradaNum,
              parcelas: nParcelasNum,
              primeiro_vencimento: primeiroVenc,
              intervalo_dias: intervaloNum,
            }
          : null,
      comissao:
        comissionadoId && (parseValorBR(comissaoPct) ?? 0) > 0
          ? {
              comissionado_id: comissionadoId,
              percentual: parseValorBR(comissaoPct) ?? 0,
              base: comissaoBase,
              modo: comissaoModo,
            }
          : null,
      ...(usaPct ? { funrural_base: baseFunruralValor } : {}),
      ...(ajustes.length > 0
        ? {
            ajustes: ajustes.map((x) => ({
              tipo: x.tipo,
              descricao: x.descricao.trim(),
              valor: parseValorBR(x.valor) ?? 0,
            })),
          }
        : {}),
      ...(base === 'CATEGORIA'
        ? {
            categorias: catLinhas.map((c) => ({
              categoria: c.categoria,
              cabecas: c.cabecas,
              peso_carcaca_kg: c.pesoCarcacaKg ?? 0,
              preco_arroba: c.precoArroba ?? 0,
            })),
          }
        : {}),
      ...(base === 'ANIMAL'
        ? {
            animais: lista.map((an, i) => ({
              animal_id: an.id,
              peso_carcaca_kg: aniLinhas[i].pesoCarcacaKg ?? 0,
              preco_arroba: aniLinhas[i].precoArroba ?? 0,
              acabamento: aniAcab[an.id]?.trim() || undefined,
              denticao: aniDent[an.id]?.trim() || undefined,
              condenado_kg: parseValorBR(aniCondKg[an.id]) || undefined,
              condenado_motivo: aniCondMot[an.id]?.trim() || undefined,
              desconto: aniLinhas[i].descontoProprio || undefined,
            })),
          }
        : {}),
      cabecas_abatidas: base === 'CATEGORIA' || base === 'ANIMAL' ? null : cabecasInformadas,
      divergencia_motivo: divergente ? motivoDiv.trim() : null,
      ...(contratoId || romaneio.contrato_id ? { contrato_id: contratoId || null } : {}),
    });
  };

  return ReactDOM.createPortal(
    <div
      role="dialog"
      aria-modal="true"
      aria-labelledby="romaneio-acerto-title"
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 10000,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        background: 'hsl(0 0% 0% / 0.5)',
        padding: '16px',
      }}
      onMouseDown={(e) => {
        if (e.target === e.currentTarget && !saving) {
          onClose();
        }
      }}
    >
      <div
        style={{
          width: '100%',
          maxWidth: '620px',
          maxHeight: '92vh',
          overflowY: 'auto',
          background: 'hsl(var(--bg-card, var(--bg-main)))',
          border: '1px solid hsl(var(--border))',
          borderRadius: '18px',
          padding: '22px',
          display: 'flex',
          flexDirection: 'column',
          gap: '14px',
          boxShadow: '0 20px 50px hsl(0 0% 0% / 0.35)',
        }}
      >
        <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
          <HandCoins size={20} style={{ color: 'hsl(142 71% 45%)' }} />
          <h3
            id="romaneio-acerto-title"
            style={{ margin: 0, fontSize: '16px', fontWeight: 800, color: 'hsl(var(--text-main))' }}
          >
            {jaAcertado ? 'Refazer acerto' : 'Acerto da venda'} — {romaneio.codigo || romaneio.id}
          </h3>
        </div>

        <p style={{ margin: 0, ...ajuda, fontSize: '13px', lineHeight: 1.5 }}>
          <strong>{romaneio.comprador || 'Comprador não informado'}</strong> ·{' '}
          {TIPO_DESTINO_LABEL[romaneio.tipo_destino] || romaneio.tipo_destino} ·{' '}
          {isLoading ? 'carregando animais…' : `${animais} cab. vivas`}
          {pesoEmbarqueKg > 0 ? ` · ${num(pesoEmbarqueKg, 0)} kg embarcados` : ''}
          {estimado > 0 ? ` · estimado ${brl(estimado)}` : ''}. O acerto atualiza a conta a receber
          e o valor de venda de cada animal.
        </p>

        {contratos.length > 0 && (
          <div style={campo}>
            <label htmlFor="acerto-contrato" style={rotulo}>
              Contrato que esta venda cumpre
            </label>
            <select
              id="acerto-contrato"
              className="tauze-input"
              value={contratoId}
              onChange={(e) => escolherContrato(e.target.value)}
            >
              <option value="">Venda fora de contrato</option>
              {contratos.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.numero || c.id.slice(0, 8).toUpperCase()}
                  {c.preco
                    ? ` · ${c.em_dolar ? valorNaMoeda(Number(c.preco), 'USD') : brl(Number(c.preco))}/${c.unidade}`
                    : ''}
                  {c.quantidade
                    ? ` · faltam ${num(Math.max(0, Number(c.quantidade) - Number(c.entregue)), 0)} ${c.unidade}`
                    : ''}
                </option>
              ))}
            </select>
            {contratoEscolhido && (
              <span style={ajuda}>
                {contratoEscolhido.falta_fixar
                  ? 'O preço deste contrato ainda não foi fixado: informe o preço combinado ou fixe antes no contrato.'
                  : 'O preço do contrato foi preenchido; ajuste se o comprador pagou diferente.'}
              </span>
            )}
          </div>
        )}

        <div style={campo}>
          <span style={rotulo}>Como o comprador pagou</span>
          <div style={{ display: 'flex', gap: '6px', flexWrap: 'wrap' }}>
            {basesDoAcerto(romaneio.especie_id).map((b) => (
              <button
                key={b}
                type="button"
                aria-pressed={base === b}
                onClick={() => setBase(b)}
                style={{
                  padding: '8px 12px',
                  borderRadius: '10px',
                  fontSize: '12px',
                  fontWeight: 700,
                  cursor: 'pointer',
                  border: `1px solid ${base === b ? 'hsl(var(--brand))' : 'hsl(var(--border))'}`,
                  background: base === b ? 'hsl(var(--brand) / 0.12)' : 'transparent',
                  color: base === b ? 'hsl(var(--brand))' : 'hsl(var(--text-main))',
                }}
              >
                {nomeDaBase(b, romaneio.especie_id)}
              </button>
            ))}
          </div>
        </div>

        {base === 'CATEGORIA' && (
          <div style={campo}>
            <span style={rotulo}>Categorias do romaneio</span>
            <div
              style={{
                display: 'grid',
                gridTemplateColumns: '1.2fr 0.7fr 1fr 1fr',
                gap: '6px',
                alignItems: 'center',
                fontSize: '11px',
                color: 'hsl(var(--text-muted))',
              }}
            >
              <span>Categoria</span>
              <span>Cabeças</span>
              <span>Carcaça (kg)</span>
              <span>Preço (R$/@)</span>
              {categoriasBase.map((c) => (
                <React.Fragment key={c.categoria}>
                  <span
                    style={{ fontSize: '13px', fontWeight: 700, color: 'hsl(var(--text-main))' }}
                  >
                    {c.categoria}
                  </span>
                  <input
                    aria-label={`Cabeças ${c.categoria}`}
                    className="tauze-input"
                    inputMode="numeric"
                    value={catCab[c.categoria] ?? String(c.cabecas)}
                    onChange={(e) => setCatCab((p) => ({ ...p, [c.categoria]: e.target.value }))}
                  />
                  <input
                    aria-label={`Carcaça ${c.categoria}`}
                    className="tauze-input"
                    inputMode="decimal"
                    value={catKg[c.categoria] ?? ''}
                    onChange={(e) => setCatKg((p) => ({ ...p, [c.categoria]: e.target.value }))}
                    placeholder="0"
                  />
                  <input
                    aria-label={`Preço ${c.categoria}`}
                    className="tauze-input"
                    inputMode="decimal"
                    value={catPreco[c.categoria] ?? ''}
                    onChange={(e) => setCatPreco((p) => ({ ...p, [c.categoria]: e.target.value }))}
                    placeholder="0,00"
                  />
                </React.Fragment>
              ))}
            </div>
            {resultado.arrobas !== null && (
              <span style={ajuda}>
                {num(resultado.arrobas, 2)} @ de carcaça
                {resultado.rendimentoPct !== null
                  ? ` · rendimento real ${num(resultado.rendimentoPct, 2)}%`
                  : ''}
              </span>
            )}
          </div>
        )}

        {base === 'ANIMAL' && (
          <div style={campo}>
            <span style={rotulo}>Carcaça de cada animal</span>
            <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap', alignItems: 'center' }}>
              <input
                aria-label="Preço padrão da arroba"
                className="tauze-input"
                style={{ maxWidth: '190px' }}
                inputMode="decimal"
                value={precoPadrao}
                onChange={(e) => setPrecoPadrao(e.target.value)}
                placeholder="Preço padrão (R$/@)"
              />
              <span style={ajuda}>Vale para o animal sem preço próprio.</span>
            </div>
            <textarea
              aria-label="Colar da planilha do frigorífico"
              className="tauze-input"
              rows={2}
              value={colar}
              onChange={(e) => setColar(e.target.value)}
              placeholder="Colar da planilha do frigorífico: brinco ; kg de carcaça ; preço (uma linha por animal)"
              style={{ resize: 'vertical' }}
            />
            {colar.trim() !== '' && (
              <button
                type="button"
                className="glass-btn secondary"
                style={{ alignSelf: 'flex-start', textTransform: 'none' }}
                onClick={colarPlanilha}
              >
                Aplicar colagem
              </button>
            )}
            <div
              style={{
                maxHeight: '240px',
                overflowY: 'auto',
                display: 'grid',
                gridTemplateColumns: '0.9fr 0.8fr 0.9fr 0.9fr 0.8fr 0.8fr 0.8fr 0.8fr 1.1fr',
                gap: '6px',
                alignItems: 'center',
                fontSize: '11px',
                color: 'hsl(var(--text-muted))',
              }}
            >
              <span>Brinco</span>
              <span>Embarque (kg)</span>
              <span>Carcaça (kg)</span>
              <span>Preço (R$/@)</span>
              <span>Acab.</span>
              <span>Dentição</span>
              <span>Desc. (R$)</span>
              <span>Cond. (kg)</span>
              <span>Motivo cond.</span>
              {lista.map((an) => {
                const kg = parseValorBR(aniKg[an.id]);
                const rend = kg && an.pesoEmbarque > 0 ? (kg / an.pesoEmbarque) * 100 : null;
                return (
                  <React.Fragment key={an.id}>
                    <span
                      style={{ fontSize: '12px', fontWeight: 700, color: 'hsl(var(--text-main))' }}
                      title={rend !== null ? `rendimento ${num(rend, 1)}%` : undefined}
                    >
                      #{an.brinco}
                      {rend !== null ? ` · ${num(rend, 1)}%` : ''}
                    </span>
                    <span style={{ fontSize: '12px' }}>
                      {an.pesoEmbarque > 0 ? num(an.pesoEmbarque, 0) : '—'}
                    </span>
                    <input
                      aria-label={`Carcaça ${an.brinco}`}
                      className="tauze-input"
                      inputMode="decimal"
                      value={aniKg[an.id] ?? ''}
                      onChange={(e) => setAniKg((p) => ({ ...p, [an.id]: e.target.value }))}
                    />
                    <input
                      aria-label={`Preço ${an.brinco}`}
                      className="tauze-input"
                      inputMode="decimal"
                      value={aniPreco[an.id] ?? ''}
                      onChange={(e) => setAniPreco((p) => ({ ...p, [an.id]: e.target.value }))}
                      placeholder={precoPadrao}
                    />
                    <input
                      aria-label={`Acabamento ${an.brinco}`}
                      className="tauze-input"
                      value={aniAcab[an.id] ?? ''}
                      onChange={(e) => setAniAcab((p) => ({ ...p, [an.id]: e.target.value }))}
                    />
                    <input
                      aria-label={`Dentição ${an.brinco}`}
                      className="tauze-input"
                      value={aniDent[an.id] ?? ''}
                      onChange={(e) => setAniDent((p) => ({ ...p, [an.id]: e.target.value }))}
                    />
                    <input
                      aria-label={`Desconto ${an.brinco}`}
                      className="tauze-input"
                      inputMode="decimal"
                      value={aniDesc[an.id] ?? ''}
                      onChange={(e) => setAniDesc((p) => ({ ...p, [an.id]: e.target.value }))}
                    />
                    <input
                      aria-label={`Kg condenados ${an.brinco}`}
                      className="tauze-input"
                      inputMode="decimal"
                      value={aniCondKg[an.id] ?? ''}
                      onChange={(e) => setAniCondKg((p) => ({ ...p, [an.id]: e.target.value }))}
                    />
                    <input
                      aria-label={`Motivo da condenação ${an.brinco}`}
                      className="tauze-input"
                      value={aniCondMot[an.id] ?? ''}
                      onChange={(e) => setAniCondMot((p) => ({ ...p, [an.id]: e.target.value }))}
                    />
                  </React.Fragment>
                );
              })}
            </div>
            {resultado.arrobas !== null && (
              <span style={ajuda}>
                {num(resultado.arrobas, 2)} @ de carcaça
                {resultado.rendimentoPct !== null
                  ? ` · rendimento do lote ${num(resultado.rendimentoPct, 2)}%`
                  : ''}
              </span>
            )}
          </div>
        )}

        <div style={duasColunas}>
          {base === 'CARCACA' && (
            <div style={campo}>
              <label htmlFor="acerto-carcaca" style={rotulo}>
                Peso de carcaça total (kg)
              </label>
              <input
                id="acerto-carcaca"
                type="text"
                inputMode="decimal"
                className="tauze-input"
                value={carcaca}
                onChange={(e) => setCarcaca(e.target.value)}
                placeholder="Soma do romaneio de abate"
              />
              {(resultado.arrobas !== null || resultado.rendimentoPct !== null) && (
                <span style={ajuda}>
                  {[
                    resultado.arrobas !== null && `${num(resultado.arrobas, 2)} @`,
                    resultado.rendimentoPct !== null &&
                      `rendimento real ${num(resultado.rendimentoPct, 2)}%`,
                  ]
                    .filter(Boolean)
                    .join(' · ')}
                </span>
              )}
            </div>
          )}
          {base === 'PESO_VIVO' && (
            <div style={campo}>
              <label htmlFor="acerto-peso-vivo" style={rotulo}>
                Peso vivo de balança (kg)
              </label>
              <input
                id="acerto-peso-vivo"
                type="text"
                inputMode="decimal"
                className="tauze-input"
                value={pesoVivo}
                onChange={(e) => setPesoVivo(e.target.value)}
                placeholder="Peso total pago"
              />
              {resultado.arrobas !== null && (
                <span style={ajuda}>
                  {num(resultado.arrobas, 2)} @ vivas (30 kg)
                  {precoNum ? ` · ${brl(precoNum * KG_VIVO_POR_ARROBA)}/@ viva` : ''}
                </span>
              )}
            </div>
          )}
          {base === 'CATEGORIA' || base === 'ANIMAL' ? null : base !== 'VALOR' ? (
            <div style={campo}>
              <label htmlFor="acerto-preco" style={rotulo}>
                {nomeDoPreco(base, romaneio.especie_id)}
              </label>
              <input
                id="acerto-preco"
                type="text"
                inputMode="decimal"
                className="tauze-input"
                value={preco}
                onChange={(e) => setPreco(e.target.value)}
                placeholder="0,00"
              />
            </div>
          ) : (
            <div style={campo}>
              <label htmlFor="acerto-bruto" style={rotulo}>
                {PRECO_ACERTO_LABEL.VALOR}
              </label>
              <input
                id="acerto-bruto"
                type="text"
                inputMode="decimal"
                className="tauze-input"
                value={valorBruto}
                onChange={(e) => setValorBruto(e.target.value)}
                placeholder="0,00"
              />
            </div>
          )}
        </div>

        <div style={duasColunas}>
          <div style={campo}>
            <label htmlFor="acerto-bonus" style={rotulo}>
              Bonificações (R$) <span style={{ fontWeight: 500 }}>(opcional)</span>
            </label>
            <input
              id="acerto-bonus"
              type="text"
              inputMode="decimal"
              className="tauze-input"
              value={ajustes.length > 0 ? paraCampo(bonificacoesNum || null) : bonificacoes}
              disabled={ajustes.length > 0}
              onChange={(e) => setBonificacoes(e.target.value)}
              placeholder="Precocidade, rastreado, cota"
            />
          </div>
          <div style={campo}>
            <label htmlFor="acerto-desc" style={rotulo}>
              Descontos (R$) <span style={{ fontWeight: 500 }}>(opcional)</span>
            </label>
            <input
              id="acerto-desc"
              type="text"
              inputMode="decimal"
              className="tauze-input"
              value={ajustes.length > 0 ? paraCampo(descontosNum || null) : descontos}
              disabled={ajustes.length > 0}
              onChange={(e) => setDescontos(e.target.value)}
              placeholder="Condenação, contusão, frete"
            />
          </div>
          <div style={campo}>
            <label htmlFor="acerto-funrural-pct" style={rotulo}>
              Funrural/Senar retido (%) <span style={{ fontWeight: 500 }}>(opcional)</span>
            </label>
            <input
              id="acerto-funrural-pct"
              type="text"
              inputMode="decimal"
              className="tauze-input"
              value={funruralPct}
              onChange={(e) => aoMudarFunruralPct(e.target.value)}
              placeholder="Ex.: 1,5"
            />
          </div>
          <div style={campo}>
            <label htmlFor="acerto-funrural" style={rotulo}>
              Funrural/Senar retido (R$)
            </label>
            <input
              id="acerto-funrural"
              type="text"
              inputMode="decimal"
              className="tauze-input"
              value={usaPct ? paraCampo(funruralNum.toFixed(2)) : funrural}
              readOnly={usaPct}
              onChange={(e) => setFunrural(e.target.value)}
              placeholder="0,00"
            />
            <span style={ajuda}>
              {usaPct
                ? `Base do Funrural: ${brl(baseFunruralValor)} (${BASE_FUNRURAL_LABEL[baseFunrural]}, conforme a Configuração fiscal).`
                : 'Só quando o comprador desconta na nota. Confira com o contador.'}
            </span>
          </div>
        </div>

        <div style={campo}>
          <span style={rotulo}>
            Bonificações e descontos em linhas <span style={{ fontWeight: 500 }}>(opcional)</span>
          </span>
          {ajustes.map((x, i) => (
            <div
              key={i}
              style={{ display: 'grid', gridTemplateColumns: '0.9fr 1.6fr 0.9fr auto', gap: '6px' }}
            >
              <select
                aria-label="Tipo"
                className="tauze-input"
                value={x.tipo}
                onChange={(e) =>
                  setAjustes((l) =>
                    l.map((y, j) =>
                      j === i ? { ...y, tipo: e.target.value as AjusteLinha['tipo'] } : y
                    )
                  )
                }
              >
                <option value="BONIFICACAO">Bonificação</option>
                <option value="DESCONTO">Desconto</option>
              </select>
              <input
                aria-label="Descrição"
                className="tauze-input"
                value={x.descricao}
                placeholder="Precoce, rastreado, contusão…"
                onChange={(e) =>
                  setAjustes((l) =>
                    l.map((y, j) => (j === i ? { ...y, descricao: e.target.value } : y))
                  )
                }
              />
              <input
                aria-label="Valor"
                className="tauze-input"
                inputMode="decimal"
                value={x.valor}
                placeholder="0,00"
                onChange={(e) =>
                  setAjustes((l) =>
                    l.map((y, j) => (j === i ? { ...y, valor: e.target.value } : y))
                  )
                }
              />
              <button
                type="button"
                aria-label="Remover linha"
                className="glass-btn secondary"
                onClick={() => setAjustes((l) => l.filter((_, j) => j !== i))}
              >
                <Trash2 size={14} />
              </button>
            </div>
          ))}
          <button
            type="button"
            className="glass-btn secondary"
            style={{ alignSelf: 'flex-start', textTransform: 'none' }}
            onClick={() =>
              setAjustes((l) => [...l, { tipo: 'BONIFICACAO', descricao: '', valor: '' }])
            }
          >
            <Plus size={14} /> Adicionar linha
          </button>
        </div>

        {base !== 'CATEGORIA' && base !== 'ANIMAL' && (
          <div style={campo}>
            <label htmlFor="acerto-cab-abat" style={rotulo}>
              Cabeças abatidas segundo o frigorífico{' '}
              <span style={{ fontWeight: 500 }}>(opcional)</span>
            </label>
            <input
              id="acerto-cab-abat"
              className="tauze-input"
              inputMode="numeric"
              style={{ maxWidth: '160px' }}
              value={cabecasAbatidas}
              onChange={(e) => setCabecasAbatidas(e.target.value)}
              placeholder={String(animais)}
            />
          </div>
        )}
        {divergente && (
          <div style={campo}>
            <span role="alert" style={{ ...ajuda, color: '#b45309', fontWeight: 600 }}>
              {concordar(
                `Divergência: ${cabecasInformadas} cabeça(s) no acerto contra ${animais} que chegaram vivas.`
              )}
            </span>
            <input
              aria-label="Motivo da divergência"
              className="tauze-input"
              value={motivoDiv}
              onChange={(e) => setMotivoDiv(e.target.value)}
              placeholder="Explique a diferença (condenação, extravio…)"
            />
          </div>
        )}

        <div style={duasColunas}>
          <div style={campo}>
            <label htmlFor="acerto-data" style={rotulo}>
              Data do acerto
            </label>
            <input
              id="acerto-data"
              type="date"
              className="tauze-input"
              value={data}
              min={dataChegada || undefined}
              max={hojeISO()}
              onChange={(e) => setData(e.target.value)}
            />
          </div>
          <div style={campo}>
            <label htmlFor="acerto-venc" style={rotulo}>
              Vencimento <span style={{ fontWeight: 500 }}>(opcional)</span>
            </label>
            <input
              id="acerto-venc"
              type="date"
              className="tauze-input"
              value={vencimento}
              min={dataEmbarque || undefined}
              onChange={(e) => setVencimento(e.target.value)}
            />
            <span style={ajuda}>Em branco, mantém o vencimento atual do título.</span>
          </div>
        </div>

        <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
          <label style={{ display: 'flex', gap: '8px', alignItems: 'center', fontSize: '13px' }}>
            <input
              type="checkbox"
              style={{ width: 16, height: 16, flex: '0 0 auto' }}
              checked={parcelar}
              onChange={(e) => setParcelar(e.target.checked)}
            />
            Receber em entrada + parcelas
          </label>
          {parcelar && (
            <>
              <div
                style={{
                  display: 'grid',
                  gridTemplateColumns: 'repeat(auto-fit, minmax(140px, 1fr))',
                  gap: '10px',
                }}
              >
                <div style={campo}>
                  <label htmlFor="acerto-entrada" style={rotulo}>
                    Entrada (R$)
                  </label>
                  <input
                    id="acerto-entrada"
                    className="tauze-input"
                    inputMode="decimal"
                    placeholder="0,00"
                    value={entradaTxt}
                    onChange={(e) => setEntradaTxt(e.target.value)}
                  />
                </div>
                <div style={campo}>
                  <label htmlFor="acerto-nparc" style={rotulo}>
                    Parcelas
                  </label>
                  <CampoNumero
                    casas={0}
                    id="acerto-nparc"
                    className="tauze-input"
                    min="1"
                    max="60"
                    value={nParcelas}
                    onChange={(e) => setNParcelas(e.target.value)}
                  />
                </div>
                <div style={campo}>
                  <label htmlFor="acerto-pvenc" style={rotulo}>
                    1º vencimento
                  </label>
                  <input
                    id="acerto-pvenc"
                    type="date"
                    className="tauze-input"
                    value={primeiroVenc}
                    min={data}
                    onChange={(e) => setPrimeiroVenc(e.target.value)}
                  />
                </div>
                <div style={campo}>
                  <label htmlFor="acerto-intervalo" style={rotulo}>
                    Intervalo (dias)
                  </label>
                  <CampoNumero
                    casas={0}
                    id="acerto-intervalo"
                    className="tauze-input"
                    min="1"
                    max="365"
                    value={intervaloDias}
                    onChange={(e) => setIntervaloDias(e.target.value)}
                  />
                </div>
              </div>
              {erroParcelas ? (
                <span style={{ ...ajuda, color: 'hsl(var(--danger))' }}>{erroParcelas}</span>
              ) : (
                previaParcelas.length > 0 && (
                  <div
                    style={{
                      fontSize: '12px',
                      display: 'flex',
                      flexDirection: 'column',
                      gap: '2px',
                    }}
                  >
                    {previaParcelas.map((l) => (
                      <div key={l.rotulo} style={linhaResumo}>
                        <span>
                          {l.rotulo} · {formatarDataBR(l.venc)}
                        </span>
                        <strong>{brl(l.valor)}</strong>
                      </div>
                    ))}
                  </div>
                )
              )}
            </>
          )}
        </div>

        <div
          style={{
            border: '1px solid hsl(var(--border))',
            borderRadius: '14px',
            padding: '12px 14px',
            display: 'flex',
            flexDirection: 'column',
            gap: '6px',
            color: 'hsl(var(--text-main))',
          }}
        >
          <div style={linhaResumo}>
            <span>Valor bruto</span>
            <strong>{brl(resultado.bruto)}</strong>
          </div>
          {resultado.bonificacoes > 0 && (
            <div style={linhaResumo}>
              <span>Bonificações</span>
              <span>+ {brl(resultado.bonificacoes)}</span>
            </div>
          )}
          {resultado.descontos > 0 && (
            <div style={linhaResumo}>
              <span>Descontos</span>
              <span>− {brl(resultado.descontos)}</span>
            </div>
          )}
          {resultado.funrural > 0 && (
            <div style={linhaResumo}>
              <span>Funrural/Senar retido</span>
              <span>− {brl(resultado.funrural)}</span>
            </div>
          )}
          <div
            style={{
              ...linhaResumo,
              borderTop: '1px solid hsl(var(--border))',
              paddingTop: '8px',
              fontSize: '15px',
            }}
          >
            <strong>Líquido a receber</strong>
            <strong style={{ color: 'hsl(142 71% 40%)' }}>
              {brl(Math.max(resultado.liquido, 0))}
            </strong>
          </div>
          {estimado > 0 && resultado.liquido > 0 && (
            <span style={ajuda}>
              {diferenca >= 0 ? 'Acima' : 'Abaixo'} do estimado em {brl(Math.abs(diferenca))} (
              {num((Math.abs(diferenca) / estimado) * 100, 1)}%)
              {animais > 0 ? ` · ${brl(resultado.liquido / animais)} por cabeça` : ''}
            </span>
          )}
          <AvisoCustoOrigem romaneioId={romaneio.id} />
        </div>

        <div style={campo}>
          <label htmlFor="acerto-obs" style={rotulo}>
            Observações <span style={{ fontWeight: 500 }}>(opcional)</span>
          </label>
          <textarea
            id="acerto-obs"
            className="tauze-input"
            rows={2}
            maxLength={500}
            value={obs}
            onChange={(e) => setObs(e.target.value)}
            placeholder="Ex.: 2 carcaças com contusão, classificação, número do romaneio de abate"
            style={{ resize: 'vertical' }}
          />
        </div>

        {abaixoContrato && contratoRend && (
          <div
            role="alert"
            style={{
              padding: '10px 14px',
              borderRadius: 10,
              background: 'rgba(245, 158, 11, 0.12)',
              border: '1px solid rgba(245, 158, 11, 0.4)',
              fontSize: 13,
              display: 'flex',
              flexDirection: 'column',
              gap: 6,
            }}
          >
            <span>
              {concordar(
                `⚠️ Rendimento real ${num(resultado.rendimentoPct ?? 0, 2)}% está ${num(abaixoContrato.pontos, 2)} ponto(s) abaixo do mínimo do contrato ${contratoRend.numero || ''} (${num(contratoRend.minimo, 1)}%). O comprador costuma descontar a diferença: sugestão de ${brl(abaixoContrato.desconto)}.`
              )}
            </span>
            {!descontoContratoAplicado && abaixoContrato.desconto > 0 && (
              <button
                type="button"
                className="glass-btn secondary"
                style={{ alignSelf: 'flex-start' }}
                onClick={() =>
                  setAjustes((l) => [
                    ...l,
                    {
                      tipo: 'DESCONTO',
                      descricao: NOME_AJUSTE_CONTRATO,
                      valor: String(abaixoContrato.desconto).replace('.', ','),
                    },
                  ])
                }
              >
                Aplicar como desconto
              </button>
            )}
            {!descontoContratoAplicado && (
              <small style={{ color: 'hsl(var(--text-muted))' }}>
                Para seguir sem o desconto, explique o motivo nas Observações.
              </small>
            )}
          </div>
        )}

        <div style={campo}>
          <label htmlFor="acerto-comissionado" style={rotulo}>
            Comissão do corretor <span style={{ fontWeight: 500 }}>(opcional)</span>
          </label>
          <div style={{ display: 'grid', gridTemplateColumns: '2fr 1fr', gap: 8 }}>
            <select
              id="acerto-comissionado"
              className="tauze-input"
              value={comissionadoId}
              onChange={(e) => setComissionadoId(e.target.value)}
            >
              <option value="">Sem comissão</option>
              {corretoresPossiveis.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.nome}
                </option>
              ))}
            </select>
            <input
              aria-label="Percentual da comissão"
              className="tauze-input"
              inputMode="decimal"
              placeholder="% ex.: 1,5"
              value={comissaoPct}
              disabled={!comissionadoId}
              onChange={(e) => setComissaoPct(e.target.value)}
            />
          </div>
          {comissionadoId && (
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8, marginTop: 8 }}>
              <select
                aria-label="Base da comissão"
                className="tauze-input"
                value={comissaoBase}
                onChange={(e) => setComissaoBase(e.target.value as 'BRUTO' | 'LIQUIDO')}
              >
                <option value="LIQUIDO">Sobre o líquido (sem Funrural)</option>
                <option value="BRUTO">Sobre o bruto</option>
              </select>
              <select
                aria-label="Vencimento da comissão"
                className="tauze-input"
                value={comissaoModo}
                onChange={(e) => setComissaoModo(e.target.value as 'NA_EMISSAO' | 'PROPORCIONAL')}
              >
                <option value="PROPORCIONAL">Acompanha o recebimento</option>
                <option value="NA_EMISSAO">Vence com o acerto</option>
              </select>
            </div>
          )}
          <span style={ajuda}>
            Gera a conta a pagar "Comissão" ligada ao romaneio; refazer o acerto recalcula.
          </span>
        </div>

        {erro && (
          <span role="alert" style={{ ...ajuda, fontSize: '12px', color: 'hsl(348 83% 47%)' }}>
            {erro}
          </span>
        )}
        {jaAcertado && (
          <span style={ajuda}>
            Acerto anterior em {formatarDataBR(romaneio.acerto_data)}:{' '}
            {brl(Number(romaneio.valor_liquido || 0))}. Confirmar substitui esse valor.
          </span>
        )}

        <div style={{ display: 'flex', justifyContent: 'flex-end', gap: '10px' }}>
          <button
            type="button"
            className="glass-btn secondary"
            disabled={saving}
            onClick={onClose}
            style={{ textTransform: 'none', fontWeight: 700 }}
          >
            Voltar
          </button>
          <button
            type="button"
            className="primary-btn"
            disabled={!valido || saving}
            onClick={confirmar}
            style={{ textTransform: 'none', fontWeight: 700, opacity: !valido || saving ? 0.6 : 1 }}
          >
            {saving ? 'Gravando…' : 'Confirmar acerto'}
          </button>
        </div>
      </div>
    </div>,
    document.body
  );
};

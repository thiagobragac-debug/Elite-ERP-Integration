import { decimal, quantia } from '../../utils/format';
import { concordar, quantos } from '../../lib/concordar';
import React, { useState, useEffect, useMemo, useRef } from 'react';
import toast from 'react-hot-toast';
import {
  FORMA_NEGOCIACAO_LABEL,
  PRECO_NEGOCIACAO_LABEL,
  contaDaNegociacao,
  valorPelaNegociacao,
  type FormaNegociacao,
} from '../../utils/negociacaoGado';
import {
  Truck,
  Scale,
  Beef,
  Plus,
  Search,
  FileText,
  MapPin,
  User,
  Calendar,
  X,
  CheckCircle2,
  Hash,
  AlertCircle,
  Filter,
  ShieldAlert,
  ArrowRight,
  Check,
  DollarSign,
  AlertTriangle,
  Package,
} from 'lucide-react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { ComparativoCepea } from '../Market/ComparativoCepea';
import { usePermissions } from '../../hooks/usePermissions';
import { useParametrosPecuaria } from '../../hooks/useParametrosPecuaria';
import {
  daMesmaEspecie,
  rendimentoDaEspecie,
  soDaEspecie,
  vendePorArroba,
} from '../../constants/especies';
import { KG_VIVO_POR_ARROBA, SEM_RACA, pesoVivoParaArrobas } from '../../constants/livestock';
import { DateInput } from '../../components/Form/DateInput';
import {
  CAPACIDADE_VEICULO_PADRAO,
  DIAS_PESAGEM_VELHA,
  cpfCnpjValido,
  descricaoPrecosCategoria,
  diasDesde,
  gtaValida,
  placaValida,
  valorPorCategoria,
  formatarDataBR,
} from '../../utils/romaneio';
import { useConfirm } from '../../contexts/ConfirmContext';
import { lerTudo, fetchAllRows } from '../../utils/supabasePaging';

// ─── Types ───────────────────────────────────────────────────────────────────

interface Animal {
  id: string;
  especie_id?: string | null;
  brinco: string;
  raca: string;
  peso_atual: number;
  sexo: string;
  categoria: string;
  status: string;
  lote_id?: string;
  lote_nome?: string;
  em_carencia?: boolean;
  /** Último dia da carência de abate (YYYY-MM-DD), quando em carência. */
  liberacao?: string | null;
  /** Data da última pesagem usada como peso atual (YYYY-MM-DD), se houver. */
  data_pesagem?: string | null;
  /** true quando o peso foi digitado na seleção (balança do embarque), não veio da última pesagem. */
  peso_balanca?: boolean;
  /** Peso da última pesagem registrada, guardado ao digitar o peso da balança (para mostrar a diferença). */
  peso_registrado?: number;
}

interface Lote {
  id: string;
  nome: string;
  status: string;
}

interface FormData {
  comprador: string;
  comprador_cnpj: string;
  data_embarque: string;
  destino: string;
  tipo_destino: 'ABATE' | 'VENDA' | 'TRANSFERENCIA';
  /** Fazenda que recebe os animais quando tipo_destino = TRANSFERENCIA, ou DESTINO_EXTERNO. */
  fazenda_destino_id?: string;
  /** Município/UF da propriedade de terceiro (entra no texto do destino). */
  municipio_destino?: string;
  gta_numero: string;
  gta_serie: string;
  gta_validade: string;
  nfe_numero: string;
  placa_veiculo: string;
  tipo_veiculo: string;
  motorista: string;
  preco_por_arroba: string;
  observacoes: string;
}

interface RomaneioEmbarqueModalProps {
  isOpen: boolean;
  onClose: () => void;
  onGerarNF: (romaneioData: any) => void;
  initialData?: any;
  /** Abre o embarque com os animais ATIVOS (fora de carência) deste lote já selecionados. */
  preselectLoteId?: string | null;
}

const getTodayStr = () => {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

/** Transferência para propriedade de terceiro (arrendamento, parceria, outro CPF): sem fazenda no sistema. */
const DESTINO_EXTERNO = 'EXTERNO';

// Sem preço padrão: um R$ 330/@ fixo ficava no formulário e virava venda se ninguém conferisse.
const PRECO_ARROBA_DEFAULT = '';

// ─── Peso da balança (animal já selecionado) ─────────────────────────────────

/** Campo de peso editável: aceita vírgula, só confirma número entre 1 e 1500 kg e reverte se inválido. */
const PesoBalancaInput: React.FC<{
  animal: Animal;
  onCommit: (id: string, kg: number) => void;
  disabled?: boolean;
}> = ({ animal, onCommit, disabled }) => {
  const [texto, setTexto] = useState<string | null>(null);
  const mostrado = texto ?? String(animal.peso_atual).replace('.', ',');
  const confirmar = () => {
    const n = numeroBr(texto);
    if (texto !== null && Number.isFinite(n) && n >= 1 && n <= 1500 && n !== animal.peso_atual) {
      onCommit(animal.id, Math.round(n * 10) / 10);
    }
    setTexto(null);
  };
  return (
    <div style={{ display: 'flex', alignItems: 'center', gap: 4, justifyContent: 'flex-end' }}>
      <input
        type="text"
        inputMode="decimal"
        aria-label={`Peso do animal ${animal.brinco} em kg`}
        title={
          animal.peso_balanca && animal.peso_registrado
            ? `Peso da balança. Última pesagem registrada: ${quantia(animal.peso_registrado)} kg`
            : 'Digite o peso da balança para corrigir o peso da última pesagem'
        }
        value={mostrado}
        disabled={disabled}
        onFocus={(e) => {
          setTexto(String(animal.peso_atual).replace('.', ','));
          e.currentTarget.select();
        }}
        onChange={(e) => setTexto(e.target.value)}
        onBlur={confirmar}
        onKeyDown={(e) => {
          if (e.key === 'Enter') {
            e.preventDefault();
            e.currentTarget.blur();
          } else if (e.key === 'Escape') {
            setTexto(null);
            e.currentTarget.blur();
          }
        }}
        style={{
          width: 64,
          textAlign: 'right',
          fontWeight: 900,
          fontSize: 12,
          color: animal.peso_balanca ? '#f59e0b' : '#10b981',
          background: 'transparent',
          border: '1px solid hsl(var(--border))',
          borderRadius: 6,
          padding: '2px 4px',
        }}
      />
      <span style={{ fontWeight: 900, fontSize: 12, color: 'hsl(var(--text-muted))' }}>kg</span>
    </div>
  );
};

// ─── Animal Card (disponível) ─────────────────────────────────────────────────

const AnimalCard: React.FC<{
  animal: Animal;
  onAdd: (animal: Animal) => void;
  bloqueiaCarencia: boolean;
  /** null = não é vendido por arroba */
  arrobasDe: (a: { peso_atual: number; especie_id?: string | null }) => number | null;
}> = ({ animal, onAdd, bloqueiaCarencia, arrobasDe }) => {
  const arrobas = arrobasDe(animal);
  const bloqueado = !!animal.em_carencia && bloqueiaCarencia;
  return (
    <div
      style={{
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'space-between',
        padding: '10px 14px',
        borderRadius: '10px',
        border: '1px solid hsl(var(--border))',
        background: 'hsl(var(--bg-card))',
        cursor: bloqueado ? 'not-allowed' : 'pointer',
        transition: 'all 0.15s',
        gap: '10px',
        opacity: bloqueado ? 0.6 : 1,
      }}
      onMouseEnter={(e) => {
        if (bloqueado) {
          return;
        }
        e.currentTarget.style.borderColor = 'hsl(var(--brand) / 0.5)';
        e.currentTarget.style.background = 'hsl(var(--brand) / 0.03)';
      }}
      onMouseLeave={(e) => {
        if (bloqueado) {
          return;
        }
        e.currentTarget.style.borderColor = 'hsl(var(--border))';
        e.currentTarget.style.background = 'hsl(var(--bg-card))';
      }}
      onClick={() => {
        if (!bloqueado) {
          onAdd(animal);
        }
      }}
    >
      <div style={{ display: 'flex', alignItems: 'center', gap: '10px', minWidth: 0 }}>
        <div
          style={{
            width: '34px',
            height: '34px',
            borderRadius: '8px',
            background: 'hsl(var(--brand) / 0.1)',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            color: 'hsl(var(--brand))',
            flexShrink: 0,
          }}
        >
          <Beef size={16} />
        </div>
        <div style={{ minWidth: 0 }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: '6px', flexWrap: 'wrap' }}>
            <span style={{ fontWeight: 800, fontSize: '13px', color: 'hsl(var(--text-main))' }}>
              #{animal.brinco}
            </span>
            <span
              style={{
                fontSize: '9px',
                fontWeight: 800,
                background:
                  animal.sexo === 'M' ? 'hsl(217 91% 60% / 0.12)' : 'hsl(316 73% 69% / 0.12)',
                color: animal.sexo === 'M' ? 'hsl(217 91% 60%)' : 'hsl(316 73% 60%)',
                padding: '2px 5px',
                borderRadius: '4px',
              }}
            >
              {animal.sexo === 'M' ? '♂ M' : animal.sexo === 'F' ? '♀ F' : 'S/ sexo'}
            </span>
            {animal.em_carencia && (
              <span
                style={{
                  fontSize: '9px',
                  fontWeight: 800,
                  color: '#ef4444',
                  background: '#ef444418',
                  padding: '2px 5px',
                  borderRadius: '4px',
                  display: 'flex',
                  alignItems: 'center',
                  gap: '3px',
                }}
              >
                <ShieldAlert size={9} /> Carência
              </span>
            )}
          </div>
          <div style={{ fontSize: '11px', color: 'hsl(var(--text-muted))', marginTop: '2px' }}>
            {animal.raca} · {animal.categoria}
            {animal.lote_nome && (
              <span style={{ color: 'hsl(var(--brand))', marginLeft: '4px' }}>
                · {animal.lote_nome}
              </span>
            )}
          </div>
        </div>
      </div>
      <div style={{ display: 'flex', alignItems: 'center', gap: '10px', flexShrink: 0 }}>
        <div style={{ textAlign: 'right' }}>
          <div style={{ fontWeight: 900, fontSize: '13px', color: '#10b981' }}>
            {animal.peso_atual.toLocaleString('pt-BR')} kg
          </div>
          {arrobas !== null && (
            <div style={{ fontSize: '10px', color: 'hsl(var(--text-muted))' }}>
              {decimal(arrobas, 1)} @
            </div>
          )}
        </div>
        {!bloqueado && (
          <div
            style={{
              width: '28px',
              height: '28px',
              borderRadius: '7px',
              background: 'hsl(var(--brand) / 0.1)',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              color: 'hsl(var(--brand))',
            }}
          >
            <Plus size={14} />
          </div>
        )}
      </div>
    </div>
  );
};

// ─── Component ────────────────────────────────────────────────────────────────

import { SidePanel } from '../Layout/SidePanel';
import { FreteVinculado } from '../Frete/FreteVinculado';
import { numeroBr } from '../../utils/numeroDigitado';
import { CampoMoeda, CampoNumero } from '../Form/CampoNumero';

// No valor fechado o campo recebe o total do lote, não o preço da arroba.
const rotuloDoPreco = (forma: FormaNegociacao) =>
  forma === 'TOTAL' ? 'Valor fechado do lote (R$)' : PRECO_NEGOCIACAO_LABEL[forma];

export const RomaneioEmbarqueModal: React.FC<RomaneioEmbarqueModalProps> = ({
  isOpen,
  onClose,
  onGerarNF,
  initialData,
  preselectLoteId,
}) => {
  const { activeFarmId, activeTenantId, especieId: criacaoAberta } = useFarmFilter();
  const { can } = usePermissions();
  const { confirm } = useConfirm();
  const queryClient = useQueryClient();

  // Modo edição: só dados documentais/logísticos de romaneio Pendente/Em Trânsito.
  // Animais, preço e valor não mudam (para isso: cancelar e refazer o embarque).
  const isEdit = !!initialData?.id;
  const emTransito = isEdit && initialData?.status === 'Em Trânsito';
  const tipoDestinoTravado = isEdit && !!initialData?.tipo_destino;

  // ── Fetch Fazenda Settings ───────────────────────────────────────────────
  const { data: fazendaSettings } = useQuery({
    queryKey: ['fazenda_settings', activeFarmId],
    queryFn: async () => {
      if (!activeFarmId) {
        return null;
      }
      const { data, error } = await supabase
        .from('fazendas')
        .select('configuracoes')
        .eq('tenant_id', activeTenantId)
        .eq('id', activeFarmId)
        .single();
      if (error) {
        throw error;
      }
      return (data?.configuracoes as any) || {};
    },
    enabled: !!activeFarmId && isOpen,
  });

  // ── Fazendas do tenant (destino de transferência) ────────────────────────
  const { data: fazendasDestino = [], isSuccess: fazendasCarregadas } = useQuery<
    { id: string; nome: string }[]
  >({
    queryKey: ['fazendas_destino_romaneio', activeTenantId, activeFarmId],
    queryFn: async () => {
      if (!activeTenantId) {
        return [];
      }
      const { data, error } = await supabase
        .from('fazendas')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .order('nome');
      if (error) {
        throw error;
      }
      return (data || []).filter((f: any) => f.id !== activeFarmId);
    },
    enabled: !!activeTenantId && isOpen,
  });

  // ── Fetch lotes ──────────────────────────────────────────────────────────
  const { data: realLotes = [] } = useQuery<Lote[]>({
    queryKey: [
      'lotes_embarque',
      activeFarmId,
      activeTenantId,
      ...(criacaoAberta ? [criacaoAberta] : []),
    ],
    queryFn: async () => {
      if (!activeFarmId || !activeTenantId) {
        return [];
      }
      const { data, error } = await soDaEspecie(
        supabase
          .from('lotes')
          .select('id, nome, status')
          .eq('tenant_id', activeTenantId)
          .eq('fazenda_id', activeFarmId)
          .eq('status', 'ATIVO'),
        criacaoAberta
      );
      if (error) {
        throw error;
      }
      return data || [];
    },
    enabled: !!activeFarmId && !!activeTenantId && isOpen,
  });

  // ── Fetch animals ────────────────────────────────────────────────────────
  const {
    data: realAnimais = [],
    isLoading: loadingAnimais,
    error: erroAnimais,
  } = useQuery<Animal[]>({
    queryKey: [
      'animais_embarque',
      activeFarmId,
      activeTenantId,
      ...(criacaoAberta ? [criacaoAberta] : []),
    ],
    queryFn: async () => {
      if (!activeFarmId || !activeTenantId) {
        return [];
      }

      // Uma linha por animal, com a última pesagem e a carência de abate já calculadas pelo servidor
      // (a mesma regra que bloqueia o embarque). Paginado: o banco devolve no máximo 1.000 por vez e
      // fazenda maior que isso perdia animais da lista sem aviso.
      const data = await fetchAllRows<any>(
        (de, ate) =>
          supabase
            .rpc('get_animais_embarque', {
              p_tenant_id: activeTenantId,
              p_fazenda_id: activeFarmId,
            })
            .range(de, ate) as any
      );

      return data.filter(daMesmaEspecie(criacaoAberta)).map((a: any) => {
        // Sem pesagem nem peso de entrada o peso fica 0 (e o embarque é
        // bloqueado até pesar) — antes assumia 450 kg, inventando peso e valor.
        const peso_atual = Number(a.peso_atual || 0);

        // Categoria zootécnica vem do cadastro (idade/estado reprodutivo). A
        // classificação por peso só é um fallback para registros sem categoria.
        let categoria = a.categoria as string;
        if (!categoria) {
          if (a.sexo === 'M') {
            categoria = peso_atual > 500 ? 'Boi Gordo' : peso_atual > 300 ? 'Garrote' : 'Bezerro';
          } else {
            categoria = peso_atual > 450 ? 'Vaca' : 'Novilha';
          }
        }

        return {
          id: a.id,
          especie_id: a.especie_id,
          brinco: a.brinco,
          raca: a.raca || SEM_RACA,
          sexo: a.sexo,
          status: a.status,
          lote_id: a.lote_id,
          lote_nome: a.lote_nome,
          peso_atual,
          data_pesagem: a.data_ultima_pesagem,
          categoria,
          em_carencia: !!a.em_carencia,
          liberacao: a.liberacao ? String(a.liberacao).slice(0, 10) : null,
        };
      });
    },
    enabled: !!activeFarmId && !!activeTenantId && isOpen && !isEdit,
  });

  // ── Step 1 state ─────────────────────────────────────────────────────────
  const [animaisSelecionados, setAnimaisSelecionados] = useState<Animal[]>([]);
  const [searchQuery, setSearchQuery] = useState('');
  const [filtroLoteId, setFiltroLoteId] = useState('');
  const [pesoMin, setPesoMin] = useState('');
  const [pesoMax, setPesoMax] = useState('');
  const [filtroSexo, setFiltroSexo] = useState('');
  const [filtroCategoria, setFiltroCategoria] = useState('');
  const [ocultarCarencia, setOcultarCarencia] = useState(false);
  const [showFilters, setShowFilters] = useState(false);

  // ── Step 2 state ─────────────────────────────────────────────────────────
  const [formData, setFormData] = useState<FormData>({
    comprador: '',
    comprador_cnpj: '',
    data_embarque: getTodayStr(),
    destino: '',
    tipo_destino: 'ABATE',
    fazenda_destino_id: '',
    gta_numero: '',
    gta_serie: '',
    gta_validade: '',
    nfe_numero: '',
    placa_veiculo: '',
    tipo_veiculo: 'TRUCK',
    motorista: '',
    preco_por_arroba: PRECO_ARROBA_DEFAULT,
    observacoes: '',
  });

  const [currentStep, setCurrentStep] = useState<1 | 2>(1);
  const [saving, setSaving] = useState(false);
  // SAN-09: o servidor travou o embarque por manejo obrigatório pendente; quem pode libera com justificativa.
  const [pendenciaSanitaria, setPendenciaSanitaria] = useState<string | null>(null);
  const [justificativaSanitaria, setJustificativaSanitaria] = useState('');
  // Preço diferente por categoria (boi, vaca, novilha...): o valor é a soma por categoria.
  const [usarPrecoCategoria, setUsarPrecoCategoria] = useState(false);
  // ROM-13: na venda o preço pode ser combinado por @, kg vivo, cabeça ou valor fechado.
  const [formaPreco, setFormaPreco] = useState<FormaNegociacao>('ARROBA');
  const [precosCategoria, setPrecosCategoria] = useState<Record<string, string>>({});

  // ── Derived ──────────────────────────────────────────────────────────────
  const selectedIds = useMemo(
    () => new Set(animaisSelecionados.map((a) => a.id)),
    [animaisSelecionados]
  );
  const pesoTotal = useMemo(
    () => animaisSelecionados.reduce((sum, a) => sum + a.peso_atual, 0),
    [animaisSelecionados]
  );
  // Valor estimado da carga, conforme o destino:
  //  - ABATE: o frigorífico paga por @ de CARCAÇA (15 kg). Peso vivo → desconta
  //    a quebra (jejum/transporte) → aplica o rendimento de carcaça → ÷ 15.
  //  - VENDA/TRANSFERÊNCIA (animal vivo): "@ viva" (30 kg) sobre o peso da balança
  //    da fazenda, sem quebra nem rendimento.
  // Quebra e rendimento são configuráveis em Configurações > Rebanho.
  const {
    rendimentoCarcacaPct: rendimentoDoGado,
    quebraEmbarquePct,
    vendaVivaCarenciaBloqueia,
  } = useParametrosPecuaria();
  // o romaneio leva uma espécie só (trava do banco)
  const especieId = animaisSelecionados[0]?.especie_id;
  const porArroba = vendePorArroba(especieId);
  const rendimentoCarcacaPct = rendimentoDaEspecie(rendimentoDoGado, especieId);
  const formaDaVenda: FormaNegociacao = !porArroba && formaPreco === 'ARROBA' ? 'KG' : formaPreco;
  const carga = useMemo(() => {
    const preco = parseFloat(formData.preco_por_arroba) || 0;
    const abate = formData.tipo_destino === 'ABATE';
    // Transferência entre fazendas do grupo não é venda: sem preço nem valor.
    const transferencia = formData.tipo_destino === 'TRANSFERENCIA';
    const pesoEntrega = abate ? pesoTotal * (1 - quebraEmbarquePct / 100) : pesoTotal;
    const arrobasUnico = abate
      ? pesoVivoParaArrobas(pesoEntrega, 'carcaca', rendimentoCarcacaPct)
      : pesoVivoParaArrobas(pesoEntrega, 'viva');
    // Preço por categoria: cada categoria com o seu R$/@; vale o preço médio ponderado nos campos únicos.
    const usaCategoria = usarPrecoCategoria && !transferencia;
    const porCategoria = valorPorCategoria(
      animaisSelecionados.map((a) => ({
        categoria: a.categoria,
        arrobas: abate
          ? pesoVivoParaArrobas(
              a.peso_atual * (1 - quebraEmbarquePct / 100),
              'carcaca',
              rendimentoCarcacaPct
            )
          : pesoVivoParaArrobas(a.peso_atual, 'viva'),
      })),
      precosCategoria
    );
    const arrobas = usaCategoria ? porCategoria.arrobas : arrobasUnico;
    // Com categoria sem preço o total seria parcial (enganoso): zera até estar completo.
    const categoriaIncompleta = usaCategoria && !porCategoria.completo;
    const precoEfetivo = usaCategoria ? (categoriaIncompleta ? 0 : porCategoria.precoMedio) : preco;
    // Venda sem preço por categoria: o valor sai da forma combinada; o R$/@ equivalente é o que o servidor grava.
    const forma: FormaNegociacao = abate || transferencia || usaCategoria ? 'ARROBA' : formaDaVenda;
    const valorPorForma =
      forma === 'TOTAL'
        ? preco
        : (valorPelaNegociacao(forma, preco, {
            cabecas: animaisSelecionados.length,
            pesoKg: pesoEntrega,
          }) ?? 0);
    const precoEquivalente = arrobasUnico > 0 ? valorPorForma / arrobasUnico : 0;
    return {
      forma,
      preco: transferencia ? 0 : forma === 'ARROBA' ? precoEfetivo : precoEquivalente,
      abate,
      transferencia,
      usaCategoria,
      porCategoria,
      pesoEntrega,
      arrobas,
      valor: transferencia
        ? 0
        : usaCategoria
          ? categoriaIncompleta
            ? 0
            : porCategoria.valor
          : forma === 'ARROBA'
            ? arrobas * preco
            : valorPorForma,
    };
  }, [
    pesoTotal,
    animaisSelecionados,
    formData.preco_por_arroba,
    formData.tipo_destino,
    formaDaVenda,
    usarPrecoCategoria,
    precosCategoria,
    quebraEmbarquePct,
    rendimentoCarcacaPct,
  ]);
  const arrobasTotal = decimal(carga.arrobas, 1);
  const valorEstimado = carga.valor.toFixed(2);
  // A carência de abate bloqueia o ABATE sempre; na VENDA de animal vivo só se a fazenda escolheu bloquear
  // (D-05: padrão é avisar e registrar). Transferência não é afetada (mesma regra do banco).
  const vendaOuAbate = formData.tipo_destino !== 'TRANSFERENCIA';
  const bloqueiaCarencia =
    formData.tipo_destino === 'ABATE' ||
    (formData.tipo_destino === 'VENDA' && vendaVivaCarenciaBloqueia);
  // VIVO-08: ao trocar o destino, sai da seleção quem passou a ser inválido
  const trocarTipoDestino = (novo: FormData['tipo_destino']) => {
    const passaABloquear = novo === 'ABATE' || (novo === 'VENDA' && vendaVivaCarenciaBloqueia);
    const removidos = passaABloquear ? animaisSelecionados.filter((a) => a.em_carencia) : [];
    setFormData((f) => ({ ...f, tipo_destino: novo }));
    if (removidos.length > 0) {
      const ids = new Set(removidos.map((a) => a.id));
      setAnimaisSelecionados((sel) => sel.filter((a) => !ids.has(a.id)));
      toast(concordar(`${removidos.length} animal(is) em carência removido(s) da seleção.`), {
        icon: '⚠️',
      });
    }
  };
  // Sem outra fazenda cadastrada, a transferência só pode ser para propriedade de terceiro.
  const destinoExterno =
    formData.tipo_destino === 'TRANSFERENCIA' &&
    (formData.fazenda_destino_id === DESTINO_EXTERNO ||
      (!formData.fazenda_destino_id && fazendasCarregadas && fazendasDestino.length === 0));
  const fazendaDestinoId =
    formData.tipo_destino === 'TRANSFERENCIA' && !destinoExterno
      ? formData.fazenda_destino_id || null
      : null;
  // @ por animal na MESMA base do total (carcaça no abate; viva nos demais).
  const arrobasDe = (a: { peso_atual: number; especie_id?: string | null }) =>
    !vendePorArroba(a.especie_id)
      ? null
      : carga.abate
        ? pesoVivoParaArrobas(
            a.peso_atual * (1 - quebraEmbarquePct / 100),
            'carcaca',
            rendimentoDaEspecie(rendimentoDoGado, a.especie_id)
          )
        : pesoVivoParaArrobas(a.peso_atual, 'viva');

  const animaisDisponiveis = useMemo(() => {
    return realAnimais.filter((a) => {
      if (selectedIds.has(a.id)) {
        return false;
      }
      if (filtroLoteId && a.lote_id !== filtroLoteId) {
        return false;
      }
      if (ocultarCarencia && a.em_carencia) {
        return false;
      }
      if (filtroSexo && a.sexo !== filtroSexo) {
        return false;
      }
      if (filtroCategoria && a.categoria !== filtroCategoria) {
        return false;
      }
      if (pesoMin && a.peso_atual < Number(pesoMin)) {
        return false;
      }
      if (pesoMax && a.peso_atual > Number(pesoMax)) {
        return false;
      }
      if (searchQuery) {
        const q = searchQuery.toLowerCase();
        return (
          a.brinco.toLowerCase().includes(q) ||
          a.raca.toLowerCase().includes(q) ||
          a.categoria.toLowerCase().includes(q) ||
          (a.lote_nome || '').toLowerCase().includes(q)
        );
      }
      return true;
    });
  }, [
    realAnimais,
    selectedIds,
    filtroLoteId,
    ocultarCarencia,
    filtroSexo,
    filtroCategoria,
    pesoMin,
    pesoMax,
    searchQuery,
  ]);

  const isFilterActive = !!(
    filtroLoteId ||
    pesoMin ||
    pesoMax ||
    filtroSexo ||
    filtroCategoria ||
    ocultarCarencia
  );
  const carenciaCount = animaisDisponiveis.filter((a) => a.em_carencia).length;

  // ── Cadastro de compradores (clientes em `parceiros`) ────────────────────
  const { data: compradores = [] } = useQuery({
    queryKey: ['compradores_romaneio', activeTenantId],
    enabled: !!activeTenantId && isOpen && !isEdit,
    staleTime: 5 * 60 * 1000,
    queryFn: async () => {
      const { data, error } = await lerTudo<any>(
        supabase
          .from('parceiros')
          .select('id, nome, cnpj_cpf')
          .eq('tenant_id', activeTenantId)
          .eq('is_customer', true)
          .eq('status', 'ATIVO')
          .order('nome')
          .order('id')
      );
      if (error) {
        throw error;
      }
      return (data || []) as { id: string; nome: string; cnpj_cpf: string | null }[];
    },
  });
  const [cadastrarComprador, setCadastrarComprador] = useState(true);
  const apenasDigitos = (v: string) => v.replace(/\D/g, '');
  const nomeNorm = formData.comprador.trim().toLowerCase();
  const compradorConhecido =
    !!nomeNorm &&
    compradores.some(
      (c) =>
        c.nome.trim().toLowerCase() === nomeNorm ||
        (!!apenasDigitos(formData.comprador_cnpj) &&
          apenasDigitos(c.cnpj_cpf || '') === apenasDigitos(formData.comprador_cnpj))
    );
  // Só oferece cadastrar quando o nome é novo e o documento (se houver) é válido.
  const podeCadastrarComprador =
    can('comercial', 'write') &&
    !isEdit &&
    // Transferência para fazenda própria: ela não é cliente.
    !fazendaDestinoId &&
    !compradorConhecido &&
    nomeNorm.length >= 3 &&
    (!formData.comprador_cnpj.trim() || cpfCnpjValido(formData.comprador_cnpj));

  const aoDigitarComprador = (valor: string) => {
    const c = compradores.find((x) => x.nome.trim().toLowerCase() === valor.trim().toLowerCase());
    // Escolheu um cliente da lista: completa o CPF/CNPJ se ainda estiver vazio.
    setFormData({
      ...formData,
      comprador: valor,
      comprador_cnpj:
        c && !formData.comprador_cnpj.trim() ? c.cnpj_cpf || '' : formData.comprador_cnpj,
    });
  };

  const cadastrarCompradorSeNovo = async () => {
    if (!cadastrarComprador || !podeCadastrarComprador || !activeTenantId) {
      return;
    }
    const { error } = await supabase.from('parceiros').insert({
      tenant_id: activeTenantId,
      nome: formData.comprador.trim(),
      cnpj_cpf: formData.comprador_cnpj.trim() || null,
      is_customer: true,
      is_supplier: false,
      is_global: true,
      status: 'ATIVO',
    });
    if (error) {
      // O romaneio já foi criado; falha no cadastro não deve desfazê-lo.
      toast('Romaneio criado, mas não foi possível salvar o comprador no cadastro.', {
        icon: '⚠️',
      });
      return;
    }
    queryClient.invalidateQueries({ queryKey: ['compradores_romaneio'] });
  };

  // ── Reset on close ───────────────────────────────────────────────────────
  useEffect(() => {
    if (!isOpen) {
      // eslint-disable-next-line react-hooks/set-state-in-effect
      setAnimaisSelecionados([]);
      setSearchQuery('');
      setFiltroLoteId('');
      setPesoMin('');
      setPesoMax('');
      setFiltroSexo('');
      setFiltroCategoria('');
      setOcultarCarencia(false);
      setShowFilters(false);
      setCurrentStep(1);
      setUsarPrecoCategoria(false);
      setPrecosCategoria({});
      setFormData({
        comprador: '',
        comprador_cnpj: '',
        data_embarque: getTodayStr(),
        destino: '',
        tipo_destino: 'ABATE',
        fazenda_destino_id: '',
        gta_numero: '',
        gta_serie: '',
        gta_validade: '',
        nfe_numero: '',
        placa_veiculo: '',
        tipo_veiculo: 'TRUCK',
        motorista: '',
        preco_por_arroba: PRECO_ARROBA_DEFAULT,
        observacoes: '',
      });
    }
  }, [isOpen, setFormData]);

  // O rascunho salvo guarda a data do dia em que foi criado: formulário ainda sem comprador abre com hoje.
  useEffect(() => {
    if (isOpen && !initialData?.id) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- embarque novo começa com a data de hoje
      setFormData((f) => (f.comprador ? f : { ...f, data_embarque: getTodayStr() }));
    }
  }, [isOpen, initialData?.id, setFormData]);

  // ── Modo edição: pré-carrega os dados do romaneio e vai direto ao passo 2 ──
  useEffect(() => {
    if (!isOpen || !initialData?.id) {
      return;
    }
    // eslint-disable-next-line react-hooks/set-state-in-effect -- reinicia o embarque a cada abertura
    setFormData({
      comprador: initialData.comprador || '',
      comprador_cnpj: initialData.comprador_cnpj || '',
      data_embarque: initialData.data || getTodayStr(),
      destino: initialData.destino || '',
      // Romaneio antigo sem tipo_destino: começa vazio para o usuário informar.
      tipo_destino: (initialData.tipo_destino || '') as FormData['tipo_destino'],
      fazenda_destino_id:
        initialData.fazenda_destino_id ||
        (initialData.tipo_destino === 'TRANSFERENCIA' ? DESTINO_EXTERNO : ''),
      gta_numero: initialData.gta_numero || '',
      gta_serie: initialData.gta_serie || '',
      gta_validade: initialData.gta_validade || '',
      nfe_numero: initialData.nfe || '',
      placa_veiculo: initialData.placa || '',
      tipo_veiculo: initialData.tipo_veiculo || 'TRUCK',
      motorista: initialData.motorista || '',
      preco_por_arroba: String(initialData.preco_por_arroba ?? PRECO_ARROBA_DEFAULT),
      observacoes: initialData.observacoes || '',
    });

    setCurrentStep(2);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, initialData?.id]);

  // ── Handlers ─────────────────────────────────────────────────────────────
  const handleAddAnimal = (animal: Animal) => {
    setAnimaisSelecionados((prev) => [...prev, animal]);
  };

  // ── Pré-seleção por lote (vindo do check-out do confinamento) ───────────────
  // Roda uma vez por abertura, quando a lista de animais termina de carregar.
  const preselecionadoRef = useRef<string | null>(null);
  useEffect(() => {
    if (!isOpen) {
      preselecionadoRef.current = null;
      return;
    }
    if (
      isEdit ||
      !preselectLoteId ||
      !activeFarmId ||
      loadingAnimais ||
      preselecionadoRef.current === preselectLoteId
    ) {
      return;
    }
    preselecionadoRef.current = preselectLoteId;
    const doLote = realAnimais.filter((a) => a.lote_id === preselectLoteId);
    const validos = doLote.filter((a) => !a.em_carencia);
    setFiltroLoteId(preselectLoteId);
    setAnimaisSelecionados(validos);
    if (doLote.length === 0) {
      toast('Nenhum animal ativo neste lote na fazenda selecionada.', { icon: 'ℹ️' });
    } else if (validos.length < doLote.length) {
      toast(
        concordar(
          `${validos.length} animal(is) do lote pré-selecionado(s); ${doLote.length - validos.length} em carência de abate ficaram de fora.`
        ),
        { icon: '⚠️' }
      );
    } else {
      toast.success(concordar(`${validos.length} animal(is) do lote pré-selecionado(s).`));
    }
  }, [isOpen, isEdit, preselectLoteId, activeFarmId, loadingAnimais, realAnimais]);

  // Peso da balança do embarque: substitui o da última pesagem só nesta carga (vira peso_embarque).
  const handlePesoBalanca = (id: string, kg: number) => {
    setAnimaisSelecionados((prev) =>
      prev.map((a) =>
        a.id === id
          ? {
              ...a,
              peso_atual: kg,
              peso_balanca: true,
              peso_registrado: a.peso_registrado ?? a.peso_atual,
              data_pesagem: getTodayStr(),
            }
          : a
      )
    );
  };

  const handleRemoveAnimal = (id: string) => {
    setAnimaisSelecionados((prev) => prev.filter((a) => a.id !== id));
  };

  const handleAddAllFiltered = () => {
    // O aviso fica FORA do updater do setState: dentro dele o React o executa duas vezes (toast
    // duplicado) e acusa "atualizar componente durante a renderização".
    const existingIds = new Set(animaisSelecionados.map((a) => a.id));
    const toAdd = animaisDisponiveis.filter(
      (a) => !existingIds.has(a.id) && !(bloqueiaCarencia && a.em_carencia)
    );
    if (toAdd.length === 0) {
      toast('Nenhum animal válido disponível para adição.', { icon: 'ℹ️' });
      return;
    }
    setAnimaisSelecionados((prev) => {
      const ja = new Set(prev.map((a) => a.id));
      return [...prev, ...toAdd.filter((a) => !ja.has(a.id))];
    });
  };

  const handleClearFilters = () => {
    setFiltroLoteId('');
    setPesoMin('');
    setPesoMax('');
    setFiltroSexo('');
    setFiltroCategoria('');
    setOcultarCarencia(false);
    setSearchQuery('');
  };

  // Formato dos documentos (opcionais só precisam estar corretos se preenchidos).
  // Devolve a mensagem do primeiro problema, ou null se estiver tudo certo.
  const validarDocumentos = (): string | null => {
    if (formData.gta_numero.trim() && !gtaValida(formData.gta_numero)) {
      return 'Número da GTA inválido: use de 3 a 20 letras/números, sem espaços.';
    }
    if (formData.placa_veiculo.trim() && !placaValida(formData.placa_veiculo)) {
      return 'Placa inválida. Use o formato ABC-1234 ou ABC1D23 (Mercosul).';
    }
    if (formData.comprador_cnpj.trim() && !cpfCnpjValido(formData.comprador_cnpj)) {
      return 'CPF/CNPJ do comprador inválido (confira os dígitos).';
    }
    return null;
  };

  // ── Save ─────────────────────────────────────────────────────────────────
  const saveRomaneio = async (justificativa?: string) => {
    if (!activeFarmId || !activeTenantId) {
      toast.error('Fazenda ou Tenant não selecionados.');
      return;
    }
    if (animaisSelecionados.length === 0) {
      toast.error('Selecione ao menos um animal para o embarque.');
      return;
    }
    if (!formData.comprador.trim()) {
      toast.error('Informe o Comprador / Destinatário.');
      return;
    }
    if (!formData.data_embarque) {
      toast.error('Informe a Data do Embarque.');
      return;
    }
    if (!formData.gta_numero.trim()) {
      toast.error('O número da GTA é obrigatório para confirmar o embarque.');
      return;
    }
    const erroDocumento = validarDocumentos();
    if (erroDocumento) {
      toast.error(erroDocumento);
      return;
    }
    const semPeso = animaisSelecionados.filter((a) => !(a.peso_atual > 0));
    if (semPeso.length > 0) {
      toast.error(
        concordar(
          `${semPeso.length} animal(is) sem peso registrado (ex.: brinco ${semPeso[0].brinco}). Pese antes de embarcar — o peso define arrobas e valor da carga.`
        )
      );
      return;
    }

    if (!['ABATE', 'VENDA', 'TRANSFERENCIA'].includes(formData.tipo_destino)) {
      toast.error('Informe o Tipo de destino do embarque.');
      return;
    }
    if (formData.tipo_destino === 'TRANSFERENCIA' && !destinoExterno && !fazendaDestinoId) {
      toast.error('Selecione a fazenda de destino da transferência.');
      return;
    }
    if (destinoExterno && (!formData.destino.trim() || !formData.municipio_destino?.trim())) {
      toast.error('Informe a propriedade e o município que recebem os animais.');
      return;
    }
    const emCarenciaSel = animaisSelecionados.filter((a) => a.em_carencia);
    let confirmaCarenciaVenda = false;
    if (formData.tipo_destino === 'VENDA' && !bloqueiaCarencia && emCarenciaSel.length > 0) {
      // D-05: avisa e registra; o comprador precisa saber
      const ate = emCarenciaSel
        .map((a) => a.liberacao)
        .filter(Boolean)
        .sort()
        .pop();
      const ok = await confirm({
        title: 'Animais em carência de abate',
        description: concordar(
          `${emCarenciaSel.length} animal(is) estão em carência de abate (ex.: brinco ${emCarenciaSel[0].brinco}${ate ? `, a última liberação é em ${formatarDataBR(ate)}` : ''}). Vender vivo é permitido, mas o comprador deve ser informado: a lista e a data de liberação ficam gravadas no romaneio e saem no PDF. Confirmar a venda?`
        ),
        confirmText: 'Confirmar venda',
        cancelText: 'Voltar',
        variant: 'warning',
      });
      if (!ok) {
        return;
      }
      confirmaCarenciaVenda = true;
    }
    if (vendaOuAbate) {
      const emCarencia = bloqueiaCarencia ? emCarenciaSel : [];
      if (emCarencia.length > 0) {
        toast.error(
          concordar(
            `${emCarencia.length} animal(is) em carência de abate (ex.: brinco ${emCarencia[0].brinco}) não podem ir para ${formData.tipo_destino === 'ABATE' ? 'abate' : 'venda'}. Remova-os ou escolha Transferência.`
          )
        );
        return;
      }
      if (carga.usaCategoria) {
        if (!carga.porCategoria.completo) {
          toast.error('Informe o preço por arroba de cada categoria (maior que zero).');
          return;
        }
      } else if (!(parseFloat(formData.preco_por_arroba) > 0)) {
        toast.error(
          carga.forma === 'ARROBA'
            ? 'Informe o preço por arroba (maior que zero).'
            : `Informe o preço (${rotuloDoPreco(carga.forma)}) maior que zero.`
        );
        return;
      }
    }

    // Validações de configuração da fazenda
    if (fazendaSettings) {
      // Peso mínimo de abate vale por animal e só para ABATE (venda/transferência
      // podem levar animais leves; a média escondia animais abaixo do mínimo).
      const pesoMinimoConfig = fazendaSettings.peso_minimo_abate_kg;
      if (pesoMinimoConfig && formData.tipo_destino === 'ABATE') {
        const leves = animaisSelecionados.filter((a) => a.peso_atual < pesoMinimoConfig);
        if (leves.length > 0) {
          toast.error(
            concordar(
              `${leves.length} animal(is) abaixo do peso mínimo de abate (${quantia(pesoMinimoConfig)} kg), ex.: brinco ${leves[0].brinco} com ${quantia(leves[0].peso_atual)} kg. Remova-os ou escolha Venda/Transferência.`
            )
          );
          return;
        }
      }

      // Chaves iguais aos valores do <select> de tipo de veículo e do CHECK do banco.
      const maxVeiculos: Record<string, number> = {
        TRUCK: fazendaSettings.capacidade_max_truck || CAPACIDADE_VEICULO_PADRAO.TRUCK,
        CARRETA: fazendaSettings.capacidade_max_carreta || CAPACIDADE_VEICULO_PADRAO.CARRETA,
        BITREM: fazendaSettings.capacidade_max_bitrem || CAPACIDADE_VEICULO_PADRAO.BITREM,
        RODOTREM: fazendaSettings.capacidade_max_rodotrem || CAPACIDADE_VEICULO_PADRAO.RODOTREM,
      };
      const maxPermitido = maxVeiculos[formData.tipo_veiculo];
      if (maxPermitido && animaisSelecionados.length > maxPermitido) {
        toast.error(
          `A capacidade máxima configurada para o veículo ${formData.tipo_veiculo} é de ${maxPermitido} animais. Foram selecionados ${animaisSelecionados.length}.`
        );
        return;
      }
    }

    // Pesagem antiga: o peso define arrobas e valor; pede confirmação (não bloqueia).
    const pesagemVelha = animaisSelecionados.filter((a) => {
      const dias = diasDesde(a.data_pesagem);
      return dias !== null && dias > DIAS_PESAGEM_VELHA;
    });
    if (pesagemVelha.length > 0) {
      const ok = await confirm({
        title: 'Pesagens antigas na carga',
        description: concordar(
          `${pesagemVelha.length} animal(is) foram pesados há mais de ${DIAS_PESAGEM_VELHA} dias (ex.: brinco ${pesagemVelha[0].brinco}). O peso usado no romaneio pode estar defasado. Embarcar mesmo assim?`
        ),
        confirmText: 'Embarcar mesmo assim',
        cancelText: 'Voltar e revisar',
        variant: 'warning',
      });
      if (!ok) {
        return;
      }
    }

    setSaving(true);
    try {
      const { preco } = carga;
      const valor_estimado = carga.valor;

      // 1. Chamar RPC para processo transacional
      const { data: romaneioId, error: rpcError } = await supabase.rpc(
        'process_romaneio_embarque',
        {
          p_payload: {
            formData: {
              comprador: formData.comprador.trim(),
              comprador_cnpj: formData.comprador_cnpj.trim() || null,
              destino:
                [
                  formData.destino.trim(),
                  destinoExterno ? (formData.municipio_destino || '').trim() : '',
                ]
                  .filter(Boolean)
                  .join(' — ') || null,
              fazenda_destino_id: fazendaDestinoId,
              placa_veiculo: formData.placa_veiculo.trim() || null,
              tipo_veiculo: formData.tipo_veiculo || 'TRUCK',
              motorista: formData.motorista.trim() || null,
              gta_numero: formData.gta_numero.trim(),
              gta_serie: formData.gta_serie.trim() || null,
              gta_validade: formData.gta_validade || null,
              nfe_numero: formData.nfe_numero.trim() || null,
              // O servidor guarda um preço médio; a composição por categoria vai junto nas observações.
              observacoes:
                [
                  formData.observacoes.trim(),
                  carga.usaCategoria ? descricaoPrecosCategoria(carga.porCategoria.linhas) : '',
                ]
                  .filter(Boolean)
                  .join('\n') || null,
              data_embarque: formData.data_embarque,
            },
            tipo_destino: formData.tipo_destino,
            confirma_carencia_venda: confirmaCarenciaVenda || undefined,
            override_sanitario: justificativa ? { justificativa } : undefined,
            animaisQtd: animaisSelecionados.length,
            valorTotal: valor_estimado,
            preco_por_arroba: Math.round(preco * 100) / 100,
            // ROM-13: forma combinada e valor digitado, para o acerto e a conferência partirem do que foi negociado.
            forma_preco: carga.transferencia || carga.usaCategoria ? undefined : carga.forma,
            preco_negociado:
              carga.transferencia || carga.usaCategoria
                ? undefined
                : parseFloat(formData.preco_por_arroba) || undefined,
            composicaoCarga: animaisSelecionados.map((a) => ({
              animal_id: a.id,
              brinco: a.brinco,
              raca: a.raca,
              sexo: a.sexo,
              categoria: a.categoria,
              peso_kg: a.peso_atual,
              arrobas: decimal(arrobasDe(a) ?? 0, 1),
              lote: a.lote_nome || null,
              em_carencia: a.em_carencia || false,
            })),
            animais: animaisSelecionados,
          },
          p_tenant_id: activeTenantId,
          p_fazenda_id: activeFarmId,
        }
      );

      if (rpcError) {
        throw rpcError;
      }

      toast.success(
        `Romaneio criado com sucesso! ${quantos(animaisSelecionados.length, 'animal está', 'animais estão')} em embarque.`
      );

      queryClient.invalidateQueries({ queryKey: ['romaneios_list'] });
      queryClient.invalidateQueries({ queryKey: ['animais_embarque'] });
      queryClient.invalidateQueries({ queryKey: ['animais'] });

      await cadastrarCompradorSeNovo();

      onGerarNF({
        comprador: formData.comprador,
        status: 'Pendente',
        romaneio_id: romaneioId,
      });
      onClose();
    } catch (error: any) {
      console.error(error);
      if (String(error?.message || '').startsWith('Bloqueio sanitário (calendário)')) {
        setPendenciaSanitaria(error.message);
      } else {
        toast.error(`Erro ao salvar romaneio: ${error.message}`);
      }
    } finally {
      setSaving(false);
    }
  };

  // ── Save (edição de dados documentais/logísticos) ─────────────────────────
  const saveEdicao = async () => {
    if (!initialData?.id || !activeTenantId) {
      toast.error('Romaneio ou Tenant não identificados.');
      return;
    }
    if (!emTransito) {
      if (!formData.comprador.trim()) {
        toast.error('Informe o Comprador / Destinatário.');
        return;
      }
      if (!formData.destino.trim()) {
        toast.error('Informe o Destino do embarque.');
        return;
      }
      if (!formData.gta_numero.trim()) {
        toast.error('O número da GTA é obrigatório.');
        return;
      }
      if (!formData.data_embarque) {
        toast.error('Informe a Data do Embarque.');
        return;
      }
    }
    const erroDocumento = validarDocumentos();
    if (erroDocumento) {
      toast.error(erroDocumento);
      return;
    }
    if (!initialData.tipo_destino && !formData.tipo_destino) {
      toast.error('Este romaneio é antigo: informe o Tipo de destino para poder concluí-lo.');
      return;
    }

    setSaving(true);
    try {
      const { error } = await supabase.rpc('update_romaneio_dados', {
        p_id: initialData.id,
        p_tenant_id: activeTenantId,
        p_dados: {
          comprador: formData.comprador.trim(),
          comprador_cnpj: formData.comprador_cnpj.trim() || null,
          destino: formData.destino.trim(),
          data_embarque: formData.data_embarque,
          gta_numero: formData.gta_numero.trim(),
          gta_serie: formData.gta_serie.trim() || null,
          gta_validade: formData.gta_validade || null,
          nfe_numero: formData.nfe_numero.trim() || null,
          placa_veiculo: formData.placa_veiculo.trim() || null,
          tipo_veiculo: formData.tipo_veiculo || 'TRUCK',
          motorista: formData.motorista.trim() || null,
          observacoes: formData.observacoes.trim() || null,
          tipo_destino: initialData.tipo_destino ? undefined : formData.tipo_destino,
          // ROM-14: o destino da transferência vai na mesma chamada (sem UPDATE direto na tabela).
          fazenda_destino_id:
            (initialData.tipo_destino || formData.tipo_destino) === 'TRANSFERENCIA'
              ? fazendaDestinoId
              : undefined,
        },
      });
      if (error) {
        throw error;
      }

      toast.success('Romaneio atualizado.');
      queryClient.invalidateQueries({ queryKey: ['romaneios_list'] });
      onClose();
    } catch (error: any) {
      console.error(error);
      toast.error(`Erro ao atualizar romaneio: ${error.message}`);
    } finally {
      setSaving(false);
    }
  };

  const faltamNoRomaneio = [
    !formData.gta_numero && 'número da GTA',
    !formData.destino && 'destino',
    !formData.comprador && 'comprador',
  ].filter((c): c is string => !!c);

  // ── Render ───────────────────────────────────────────────────────────────
  if (!isOpen) {
    return null;
  }

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      size="1024px"
      title={isEdit ? `Editar Romaneio ${initialData?.codigo || ''}`.trim() : 'Romaneio & Embarque'}
      icon={Truck}
      customFooter={
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: '16px',
            flex: 1,
            padding: '16px 24px',
            borderTop: '1px solid hsl(var(--border))',
            justifyContent: 'flex-end',
            flexWrap: 'wrap',
            background: 'hsl(var(--bg-main))',
          }}
        >
          {pendenciaSanitaria && (
            <div
              role="alert"
              style={{
                flexBasis: '100%',
                display: 'flex',
                flexDirection: 'column',
                gap: 8,
                padding: 12,
                borderRadius: 8,
                border: '1px solid hsl(var(--warning, 38 92% 50%))',
              }}
            >
              <strong>Embarque travado pelo calendário sanitário</strong>
              <span style={{ fontSize: 13 }}>{pendenciaSanitaria}</span>
              <textarea
                className="tauze-input"
                rows={2}
                placeholder="Justificativa para liberar (mín. 10 caracteres; fica gravada e auditada)"
                value={justificativaSanitaria}
                onChange={(e) => setJustificativaSanitaria(e.target.value)}
              />
              <div style={{ display: 'flex', gap: 8, justifyContent: 'flex-end' }}>
                <button
                  type="button"
                  className="glass-btn"
                  onClick={() => {
                    setPendenciaSanitaria(null);
                    setJustificativaSanitaria('');
                  }}
                >
                  Voltar e revisar
                </button>
                <button
                  type="button"
                  className="primary-btn"
                  disabled={saving || justificativaSanitaria.trim().length < 10}
                  onClick={() => saveRomaneio(justificativaSanitaria.trim())}
                >
                  Liberar e embarcar
                </button>
              </div>
            </div>
          )}
          <button type="button" onClick={onClose} className="glass-btn" disabled={saving}>
            Cancelar
          </button>
          {isEdit ? (
            <button
              type="button"
              onClick={saveEdicao}
              className="primary-btn"
              disabled={
                saving ||
                (!emTransito && (!formData.gta_numero || !formData.destino || !formData.comprador))
              }
            >
              {saving ? 'Salvando...' : 'Salvar alterações'} <Check size={16} />
            </button>
          ) : currentStep === 1 ? (
            <button
              type="button"
              onClick={() => setCurrentStep(2)}
              className="primary-btn"
              disabled={animaisSelecionados.length === 0}
            >
              CONTINUAR <ArrowRight size={16} />
            </button>
          ) : (
            <>
              {faltamNoRomaneio.length > 0 && (
                <span role="status" style={{ fontSize: '12px', color: 'hsl(var(--danger))' }}>
                  Falta preencher: {faltamNoRomaneio.join(', ')}
                </span>
              )}
              <button
                type="button"
                onClick={() => saveRomaneio()}
                className="primary-btn"
                disabled={saving || faltamNoRomaneio.length > 0}
              >
                {saving ? 'Salvando...' : 'Confirmar embarque'} <ArrowRight size={16} />
              </button>
            </>
          )}
        </div>
      }
    >
      <div style={{ display: 'flex', flexDirection: 'column', height: '100%' }}>
        {/* Content Layout */}
        <div style={{ display: 'flex', gap: '0', flex: 1, minHeight: 0 }}>
          {/* Sidebar */}
          <div
            style={{
              width: '220px',
              flexShrink: 0,
              display: 'flex',
              flexDirection: 'column',
              gap: '8px',
              padding: '24px 16px',
              borderRight: '1px solid hsl(var(--border))',
            }}
          >
            {[
              { num: 1, label: 'Seleção de Animais', icon: Beef, desc: 'Escolha dos animais' },
              { num: 2, label: 'Documentação e GTA', icon: FileText, desc: 'Emissão e Destino' },
            ].map((step) => {
              const isActive = currentStep === step.num;
              const isCompleted = step.num === 1 ? animaisSelecionados.length > 0 : false;
              const Icon = step.icon;
              const bloqueado = isEdit
                ? step.num === 1
                : step.num === 2 && animaisSelecionados.length === 0;

              return (
                <button
                  key={step.num}
                  type="button"
                  onClick={() => {
                    if (bloqueado) {
                      return;
                    }
                    setCurrentStep(step.num as 1 | 2);
                  }}
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '12px',
                    padding: '12px',
                    borderRadius: '12px',
                    border: 'none',
                    background: isActive ? `hsl(var(--brand) / 0.15)` : 'transparent',
                    color: isActive ? 'hsl(var(--brand))' : 'hsl(var(--text-secondary))',
                    cursor: bloqueado ? 'not-allowed' : 'pointer',
                    opacity: bloqueado ? 0.4 : 1,
                    textAlign: 'left',
                    fontWeight: isActive ? 700 : 500,
                    transition: 'all 0.2s',
                    boxShadow: isActive ? `inset 3px 0 0 hsl(var(--brand))` : 'none',
                  }}
                >
                  <div
                    style={{
                      width: '32px',
                      height: '32px',
                      borderRadius: '8px',
                      background:
                        isCompleted && !isActive
                          ? '#10b981'
                          : isActive
                            ? `hsl(var(--brand) / 0.2)`
                            : 'hsl(var(--bg-main))',
                      color:
                        isCompleted && !isActive
                          ? '#fff'
                          : isActive
                            ? 'hsl(var(--brand))'
                            : 'hsl(var(--text-muted))',
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                      flexShrink: 0,
                    }}
                  >
                    {isCompleted && !isActive ? <CheckCircle2 size={16} /> : <Icon size={16} />}
                  </div>
                  <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column' }}>
                    <span style={{ fontSize: '13px' }}>{step.label}</span>
                    {isActive && (
                      <span
                        style={{
                          fontSize: '10px',
                          color: 'inherit',
                          opacity: 0.8,
                          marginTop: '2px',
                          lineHeight: '1.2',
                        }}
                      >
                        {step.desc}
                      </span>
                    )}
                  </div>
                </button>
              );
            })}
          </div>

          {/* Right Panel Content */}
          <div
            style={{
              flex: 1,
              display: 'flex',
              flexDirection: 'column',
              background: 'hsl(var(--bg-card))',
              border: '1px solid hsl(var(--border))',
              borderRadius: '16px',
              overflow: 'hidden',
            }}
          >
            {currentStep === 1 && (
              <div
                style={{ flex: 1, display: 'flex', flexDirection: 'column', overflow: 'hidden' }}
              >
                {/* Title removed, moved to Toolbar */}
                <div
                  style={{ flex: 1, display: 'flex', flexDirection: 'column', overflow: 'hidden' }}
                >
                  {/* Toolbar */}
                  <div
                    style={{
                      padding: '12px 24px',
                      borderBottom: '1px solid hsl(var(--border))',
                      display: 'flex',
                      gap: '12px',
                      alignItems: 'center',
                      flexShrink: 0,
                      background: 'hsl(var(--bg-card))',
                      position: 'relative',
                      zIndex: 20,
                    }}
                  >
                    {/* Title inside Toolbar */}
                    <div
                      style={{
                        flexShrink: 0,
                        paddingRight: '16px',
                        borderRight: '1px solid hsl(var(--border))',
                      }}
                    >
                      <h3
                        style={{
                          fontSize: '14px',
                          fontWeight: 800,
                          margin: '0',
                          color: 'hsl(var(--text-main))',
                        }}
                      >
                        1. Seleção de Animais
                      </h3>
                      <p
                        style={{
                          fontSize: '11px',
                          color: 'hsl(var(--text-muted))',
                          margin: '2px 0 0 0',
                        }}
                      >
                        Escolha os animais
                      </p>
                    </div>
                    {/* Search */}
                    <div style={{ position: 'relative', flex: 1 }}>
                      <Search
                        size={15}
                        style={{
                          position: 'absolute',
                          left: '13px',
                          top: '50%',
                          transform: 'translateY(-50%)',
                          color: 'hsl(var(--text-muted))',
                          pointerEvents: 'none',
                        }}
                      />
                      <input
                        className="tauze-input"
                        type="text"
                        placeholder="Buscar por brinco, raça, lote..."
                        value={searchQuery}
                        onChange={(e) => setSearchQuery(e.target.value)}
                        style={{ paddingLeft: '38px', height: '40px', fontSize: '13px' }}
                        autoComplete="off"
                      />
                    </div>

                    {/* Filters toggle */}
                    <button
                      type="button"
                      onClick={() => setShowFilters(!showFilters)}
                      style={{
                        height: '40px',
                        padding: '0 16px',
                        borderRadius: '10px',
                        border: `1px solid ${isFilterActive || showFilters ? 'hsl(var(--brand))' : 'hsl(var(--border))'}`,
                        background: showFilters
                          ? 'hsl(var(--brand) / 0.08)'
                          : 'hsl(var(--bg-main))',
                        color:
                          isFilterActive || showFilters
                            ? 'hsl(var(--brand))'
                            : 'hsl(var(--text-main))',
                        fontSize: '13px',
                        fontWeight: 700,
                        cursor: 'pointer',
                        display: 'flex',
                        alignItems: 'center',
                        gap: '6px',
                        position: 'relative',
                        transition: 'all 0.15s',
                        flexShrink: 0,
                      }}
                    >
                      <Filter size={15} />
                      Filtros
                      {isFilterActive && (
                        <span
                          style={{
                            width: '7px',
                            height: '7px',
                            borderRadius: '50%',
                            background: '#10b981',
                            position: 'absolute',
                            top: '7px',
                            right: '7px',
                          }}
                        />
                      )}
                    </button>

                    {/* Add all */}
                    {animaisDisponiveis.length > 0 && (
                      <button
                        type="button"
                        onClick={handleAddAllFiltered}
                        style={{
                          height: '40px',
                          padding: '0 16px',
                          borderRadius: '10px',
                          border: '1px solid hsl(var(--brand) / 0.3)',
                          background: 'hsl(var(--brand) / 0.08)',
                          color: 'hsl(var(--brand))',
                          fontSize: '13px',
                          fontWeight: 800,
                          cursor: 'pointer',
                          display: 'flex',
                          alignItems: 'center',
                          gap: '6px',
                          flexShrink: 0,
                          transition: 'all 0.15s',
                        }}
                        onMouseEnter={(e) =>
                          (e.currentTarget.style.background = 'hsl(var(--brand) / 0.14)')
                        }
                        onMouseLeave={(e) =>
                          (e.currentTarget.style.background = 'hsl(var(--brand) / 0.08)')
                        }
                      >
                        <Plus size={15} /> Adicionar todos ({animaisDisponiveis.length})
                      </button>
                    )}
                    {/* Filter Panel (overlay absolute) */}
                    {showFilters && (
                      <div
                        style={{
                          position: 'absolute',
                          top: '100%',
                          left: 0,
                          right: 0,
                          padding: '16px 24px',
                          borderBottom: '1px solid hsl(var(--border))',
                          background: 'hsl(var(--bg-card))',
                          boxShadow: '0 10px 25px -5px rgba(0, 0, 0, 0.4)',
                          display: 'flex',
                          gap: '16px',
                          flexWrap: 'wrap',
                          alignItems: 'flex-end',
                          zIndex: 30,
                        }}
                      >
                        {/* Lote */}
                        <div>
                          <label
                            style={{
                              display: 'block',
                              fontSize: '11px',
                              fontWeight: 700,
                              color: 'hsl(var(--text-muted))',
                              marginBottom: '5px',
                            }}
                          >
                            Lote
                          </label>
                          <select
                            className="tauze-input"
                            value={filtroLoteId}
                            onChange={(e) => setFiltroLoteId(e.target.value)}
                            style={{ height: '36px', fontSize: '12px', minWidth: '160px' }}
                          >
                            <option value="">Todos os lotes</option>
                            {realLotes.map((l) => (
                              <option key={l.id} value={l.id}>
                                {l.nome}
                              </option>
                            ))}
                          </select>
                        </div>

                        {/* Peso */}
                        <div>
                          <label
                            style={{
                              display: 'block',
                              fontSize: '11px',
                              fontWeight: 700,
                              color: 'hsl(var(--text-muted))',
                              marginBottom: '5px',
                            }}
                          >
                            Peso Mín. (kg)
                          </label>
                          <CampoNumero
                            className="tauze-input"
                            style={{ width: '90px', height: '36px', fontSize: '12px' }}
                            placeholder="Ex: 400"
                            value={pesoMin}
                            onChange={(e) => setPesoMin(e.target.value)}
                          />
                        </div>
                        <div>
                          <label
                            style={{
                              display: 'block',
                              fontSize: '11px',
                              fontWeight: 700,
                              color: 'hsl(var(--text-muted))',
                              marginBottom: '5px',
                            }}
                          >
                            Peso Máx. (kg)
                          </label>
                          <CampoNumero
                            className="tauze-input"
                            style={{ width: '90px', height: '36px', fontSize: '12px' }}
                            placeholder="Ex: 650"
                            value={pesoMax}
                            onChange={(e) => setPesoMax(e.target.value)}
                          />
                        </div>

                        {/* Sexo */}
                        <div>
                          <label
                            style={{
                              display: 'block',
                              fontSize: '11px',
                              fontWeight: 700,
                              color: 'hsl(var(--text-muted))',
                              marginBottom: '5px',
                            }}
                          >
                            Sexo
                          </label>
                          <div style={{ display: 'flex', gap: '6px' }}>
                            {['', 'M', 'F'].map((sex) => (
                              <button
                                key={sex}
                                type="button"
                                onClick={() => setFiltroSexo(sex)}
                                style={{
                                  height: '36px',
                                  padding: '0 12px',
                                  borderRadius: '8px',
                                  fontSize: '12px',
                                  fontWeight: 700,
                                  background:
                                    filtroSexo === sex
                                      ? 'hsl(var(--brand))'
                                      : 'hsl(var(--bg-main))',
                                  color: filtroSexo === sex ? '#fff' : 'hsl(var(--text-main))',
                                  border: `1px solid ${filtroSexo === sex ? 'transparent' : 'hsl(var(--border))'}`,
                                  cursor: 'pointer',
                                  transition: 'all 0.15s',
                                }}
                              >
                                {sex === '' ? 'Todos' : sex === 'M' ? 'Machos' : 'Fêmeas'}
                              </button>
                            ))}
                          </div>
                        </div>

                        {/* Categoria */}
                        <div>
                          <label
                            style={{
                              display: 'block',
                              fontSize: '11px',
                              fontWeight: 700,
                              color: 'hsl(var(--text-muted))',
                              marginBottom: '5px',
                            }}
                          >
                            Categoria
                          </label>
                          <div style={{ display: 'flex', gap: '6px', flexWrap: 'wrap' }}>
                            {['', 'Boi Gordo', 'Vaca', 'Novilha', 'Garrote'].map((cat) => (
                              <button
                                key={cat}
                                type="button"
                                onClick={() => setFiltroCategoria(cat)}
                                style={{
                                  height: '36px',
                                  padding: '0 12px',
                                  borderRadius: '8px',
                                  fontSize: '12px',
                                  fontWeight: 700,
                                  background:
                                    filtroCategoria === cat
                                      ? 'hsl(var(--brand))'
                                      : 'hsl(var(--bg-main))',
                                  color: filtroCategoria === cat ? '#fff' : 'hsl(var(--text-main))',
                                  border: `1px solid ${filtroCategoria === cat ? 'transparent' : 'hsl(var(--border))'}`,
                                  cursor: 'pointer',
                                  transition: 'all 0.15s',
                                }}
                              >
                                {cat === '' ? 'Todas' : cat}
                              </button>
                            ))}
                          </div>
                        </div>

                        {/* Carência toggle */}
                        <label
                          style={{
                            display: 'flex',
                            alignItems: 'center',
                            gap: '8px',
                            height: '36px',
                            padding: '0 12px',
                            borderRadius: '8px',
                            border: `1px solid ${ocultarCarencia ? 'hsl(142 71% 45% / 0.3)' : 'hsl(var(--border))'}`,
                            background: ocultarCarencia
                              ? 'hsl(142 71% 45% / 0.08)'
                              : 'hsl(var(--bg-main))',
                            cursor: 'pointer',
                            fontSize: '12px',
                            fontWeight: 700,
                            color: ocultarCarencia ? '#10b981' : 'hsl(var(--text-main))',
                            transition: 'all 0.15s',
                          }}
                        >
                          <input
                            type="checkbox"
                            checked={ocultarCarencia}
                            onChange={(e) => setOcultarCarencia(e.target.checked)}
                            style={{
                              accentColor: '#10b981',
                              width: '13px',
                              height: '13px',
                              cursor: 'pointer',
                            }}
                          />
                          <ShieldAlert size={13} />
                          Ocultar em Carência
                        </label>

                        {/* Clear */}
                        {isFilterActive && (
                          <button
                            type="button"
                            onClick={handleClearFilters}
                            style={{
                              height: '36px',
                              padding: '0 14px',
                              borderRadius: '8px',
                              fontSize: '12px',
                              fontWeight: 700,
                              background: 'transparent',
                              color: 'hsl(var(--text-muted))',
                              border: '1px solid hsl(var(--border))',
                              cursor: 'pointer',
                              display: 'flex',
                              alignItems: 'center',
                              gap: '5px',
                            }}
                          >
                            <X size={13} /> Limpar
                          </button>
                        )}
                      </div>
                    )}
                  </div>{' '}
                  {/* End Toolbar */}
                  {/* Dual Panel */}
                  <div style={{ flex: 1, display: 'flex', overflow: 'hidden' }}>
                    {/* LEFT — Disponíveis */}
                    <div
                      style={{
                        flex: '1 1 55%',
                        display: 'flex',
                        flexDirection: 'column',
                        borderRight: '1px solid hsl(var(--border))',
                        overflow: 'hidden',
                      }}
                    >
                      {/* Left header */}
                      <div
                        style={{
                          padding: '12px 20px',
                          borderBottom: '1px solid hsl(var(--border))',
                          display: 'flex',
                          alignItems: 'center',
                          justifyContent: 'space-between',
                          background: 'hsl(var(--bg-card))',
                          flexShrink: 0,
                        }}
                      >
                        <span
                          style={{
                            fontSize: '12px',
                            fontWeight: 800,
                            color: 'hsl(var(--text-muted))',
                          }}
                        >
                          Disponíveis
                        </span>
                        <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
                          {carenciaCount > 0 && (
                            <span
                              style={{
                                fontSize: '11px',
                                fontWeight: 700,
                                color: '#ef4444',
                                background: '#ef444412',
                                padding: '2px 8px',
                                borderRadius: '6px',
                                display: 'flex',
                                alignItems: 'center',
                                gap: '4px',
                              }}
                            >
                              <AlertTriangle size={11} /> {carenciaCount} em carência
                            </span>
                          )}
                          <span
                            style={{
                              fontSize: '12px',
                              fontWeight: 800,
                              color: 'hsl(var(--text-main))',
                              background: 'hsl(var(--bg-main))',
                              padding: '3px 10px',
                              borderRadius: '20px',
                              border: '1px solid hsl(var(--border))',
                            }}
                          >
                            {animaisDisponiveis.length}
                          </span>
                        </div>
                      </div>

                      {/* List */}
                      <div
                        style={{
                          flex: 1,
                          overflowY: 'auto',
                          padding: '12px 16px',
                          display: 'flex',
                          flexDirection: 'column',
                          gap: '6px',
                        }}
                      >
                        {loadingAnimais ? (
                          Array(6)
                            .fill(0)
                            .map((_, i) => (
                              <div
                                key={i}
                                style={{
                                  height: '62px',
                                  borderRadius: '10px',
                                  background: 'hsl(var(--bg-card))',
                                  border: '1px solid hsl(var(--border))',
                                  animation: 'pulse 1.5s ease-in-out infinite',
                                }}
                              />
                            ))
                        ) : animaisDisponiveis.length === 0 ? (
                          <div
                            style={{
                              flex: 1,
                              display: 'flex',
                              flexDirection: 'column',
                              alignItems: 'center',
                              justifyContent: 'center',
                              padding: '40px 20px',
                              textAlign: 'center',
                              gap: '10px',
                            }}
                          >
                            <AlertCircle
                              size={28}
                              style={{ color: 'hsl(var(--text-muted) / 0.4)' }}
                            />
                            <p
                              style={{
                                margin: 0,
                                fontSize: '14px',
                                fontWeight: 700,
                                color: 'hsl(var(--text-muted))',
                              }}
                            >
                              {isFilterActive || searchQuery
                                ? 'Nenhum animal com estes filtros'
                                : erroAnimais
                                  ? `Não foi possível carregar os animais: ${(erroAnimais as Error).message}`
                                  : 'Nenhum animal disponível para embarque'}
                            </p>
                            {(isFilterActive || searchQuery) && (
                              <button
                                type="button"
                                onClick={handleClearFilters}
                                style={{
                                  padding: '6px 16px',
                                  borderRadius: '8px',
                                  fontSize: '12px',
                                  fontWeight: 700,
                                  background: 'hsl(var(--brand) / 0.1)',
                                  color: 'hsl(var(--brand))',
                                  border: '1px solid hsl(var(--brand) / 0.2)',
                                  cursor: 'pointer',
                                }}
                              >
                                Limpar filtros
                              </button>
                            )}
                          </div>
                        ) : (
                          <>
                            {animaisDisponiveis.slice(0, 100).map((animal) => (
                              <AnimalCard
                                key={animal.id}
                                animal={animal}
                                onAdd={handleAddAnimal}
                                bloqueiaCarencia={bloqueiaCarencia}
                                arrobasDe={arrobasDe}
                              />
                            ))}
                            {animaisDisponiveis.length > 100 && (
                              <div
                                style={{
                                  padding: '12px',
                                  textAlign: 'center',
                                  fontSize: '12px',
                                  color: 'hsl(var(--text-muted))',
                                  background: 'hsl(var(--bg-main))',
                                  borderRadius: '8px',
                                  border: '1px dashed hsl(var(--border))',
                                }}
                              >
                                Mostrando os primeiros 100 de {animaisDisponiveis.length} animais
                                disponíveis.
                                <br />
                                Use a busca e os filtros acima para refinar.
                              </div>
                            )}
                          </>
                        )}
                      </div>
                    </div>

                    {/* RIGHT — Selecionados */}
                    <div
                      style={{
                        flex: '1 1 45%',
                        display: 'flex',
                        flexDirection: 'column',
                        overflow: 'hidden',
                      }}
                    >
                      {/* Right header */}
                      <div
                        style={{
                          padding: '12px 20px',
                          borderBottom: '1px solid hsl(var(--border))',
                          display: 'flex',
                          alignItems: 'center',
                          justifyContent: 'space-between',
                          background: 'hsl(var(--bg-card))',
                          flexShrink: 0,
                        }}
                      >
                        <span
                          style={{
                            fontSize: '12px',
                            fontWeight: 800,
                            color: 'hsl(var(--text-muted))',
                          }}
                        >
                          Selecionados
                        </span>
                        <div style={{ display: 'flex', gap: '8px', alignItems: 'center' }}>
                          {animaisSelecionados.length > 0 && (
                            <button
                              type="button"
                              onClick={() => setAnimaisSelecionados([])}
                              style={{
                                fontSize: '11px',
                                fontWeight: 700,
                                color: 'hsl(var(--text-muted))',
                                background: 'transparent',
                                border: 'none',
                                cursor: 'pointer',
                                padding: '3px 8px',
                                borderRadius: '6px',
                              }}
                              onMouseEnter={(e) => (e.currentTarget.style.color = '#ef4444')}
                              onMouseLeave={(e) =>
                                (e.currentTarget.style.color = 'hsl(var(--text-muted))')
                              }
                            >
                              Limpar tudo
                            </button>
                          )}
                          <span
                            style={{
                              fontSize: '12px',
                              fontWeight: 800,
                              color:
                                animaisSelecionados.length > 0
                                  ? '#10b981'
                                  : 'hsl(var(--text-muted))',
                              background:
                                animaisSelecionados.length > 0
                                  ? 'hsl(142 71% 45% / 0.1)'
                                  : 'hsl(var(--bg-main))',
                              padding: '3px 10px',
                              borderRadius: '20px',
                              border: `1px solid ${animaisSelecionados.length > 0 ? 'hsl(142 71% 45% / 0.2)' : 'hsl(var(--border))'}`,
                              transition: 'all 0.2s',
                            }}
                          >
                            {animaisSelecionados.length}
                          </span>
                        </div>
                      </div>

                      {/* Destino: define carência, base da @ e valor — por isso é escolhido antes de selecionar */}
                      <div
                        style={{
                          padding: '8px 16px',
                          borderBottom: '1px solid hsl(var(--border))',
                          display: 'flex',
                          alignItems: 'center',
                          gap: '8px',
                          flexShrink: 0,
                        }}
                      >
                        <span
                          style={{
                            fontSize: '11px',
                            fontWeight: 700,
                            color: 'hsl(var(--text-muted))',
                            whiteSpace: 'nowrap',
                          }}
                        >
                          Destino
                        </span>
                        <select
                          className="tauze-input"
                          aria-label="Tipo de destino do embarque"
                          value={formData.tipo_destino}
                          onChange={(e) =>
                            trocarTipoDestino(e.target.value as FormData['tipo_destino'])
                          }
                          style={{ height: '32px', fontSize: '12px', flex: 1, cursor: 'pointer' }}
                        >
                          <option value="ABATE">Abate (frigorífico) — @ de carcaça</option>
                          <option value="VENDA">Venda (animal vivo) — @ viva</option>
                          <option value="TRANSFERENCIA">Transferência (sem venda)</option>
                        </select>
                      </div>

                      {/* Selected list */}
                      <div
                        style={{
                          flex: 1,
                          overflowY: 'auto',
                          padding: '12px 16px',
                          display: 'flex',
                          flexDirection: 'column',
                          gap: '6px',
                        }}
                      >
                        {animaisSelecionados.length === 0 ? (
                          <div
                            style={{
                              flex: 1,
                              display: 'flex',
                              flexDirection: 'column',
                              alignItems: 'center',
                              justifyContent: 'center',
                              padding: '40px 20px',
                              textAlign: 'center',
                              gap: '10px',
                              border: '2px dashed hsl(var(--border) / 0.5)',
                              borderRadius: '12px',
                              margin: '8px 0',
                            }}
                          >
                            <Package size={28} style={{ color: 'hsl(var(--text-muted) / 0.3)' }} />
                            <p
                              style={{
                                margin: 0,
                                fontSize: '13px',
                                fontWeight: 600,
                                color: 'hsl(var(--text-muted))',
                              }}
                            >
                              Clique nos animais à esquerda para adicioná-los ao embarque
                            </p>
                          </div>
                        ) : (
                          <>
                            {animaisSelecionados.map((animal, idx) => {
                              const arrobas = arrobasDe(animal);
                              return (
                                <div
                                  key={animal.id}
                                  style={{
                                    display: 'flex',
                                    alignItems: 'center',
                                    justifyContent: 'space-between',
                                    padding: '8px 12px',
                                    borderRadius: '9px',
                                    border: '1px solid hsl(var(--border))',
                                    background: 'hsl(var(--bg-card))',
                                    gap: '8px',
                                  }}
                                >
                                  <div
                                    style={{
                                      display: 'flex',
                                      alignItems: 'center',
                                      gap: '8px',
                                      minWidth: 0,
                                    }}
                                  >
                                    <span
                                      style={{
                                        width: '20px',
                                        height: '20px',
                                        borderRadius: '6px',
                                        background: 'hsl(var(--brand) / 0.1)',
                                        color: 'hsl(var(--brand))',
                                        fontSize: '10px',
                                        fontWeight: 900,
                                        display: 'flex',
                                        alignItems: 'center',
                                        justifyContent: 'center',
                                        flexShrink: 0,
                                      }}
                                    >
                                      {idx + 1}
                                    </span>
                                    <div style={{ minWidth: 0 }}>
                                      <div
                                        style={{
                                          fontWeight: 800,
                                          fontSize: '12px',
                                          color: 'hsl(var(--text-main))',
                                          display: 'flex',
                                          alignItems: 'center',
                                          gap: '5px',
                                        }}
                                      >
                                        #{animal.brinco}
                                        {animal.em_carencia && (
                                          <ShieldAlert size={11} style={{ color: '#ef4444' }} />
                                        )}
                                      </div>
                                      <div
                                        style={{
                                          fontSize: '10px',
                                          color: 'hsl(var(--text-muted))',
                                        }}
                                      >
                                        {animal.raca} · {animal.categoria}
                                      </div>
                                    </div>
                                  </div>
                                  <div
                                    style={{
                                      display: 'flex',
                                      alignItems: 'center',
                                      gap: '10px',
                                      flexShrink: 0,
                                    }}
                                  >
                                    <div style={{ textAlign: 'right' }}>
                                      <div
                                        style={{
                                          fontWeight: 900,
                                          fontSize: '12px',
                                          color: '#10b981',
                                        }}
                                      >
                                        <PesoBalancaInput
                                          animal={animal}
                                          onCommit={handlePesoBalanca}
                                          disabled={isEdit}
                                        />
                                      </div>
                                      <div
                                        style={{
                                          fontSize: '10px',
                                          color: 'hsl(var(--text-muted))',
                                        }}
                                      >
                                        {[
                                          arrobas === null ? '' : `${decimal(arrobas, 1)} @`,
                                          animal.peso_balanca ? 'balança' : '',
                                        ]
                                          .filter(Boolean)
                                          .join(' · ')}
                                      </div>
                                    </div>
                                    <button
                                      type="button"
                                      onClick={() => handleRemoveAnimal(animal.id)}
                                      style={{
                                        width: '26px',
                                        height: '26px',
                                        borderRadius: '7px',
                                        background: 'hsl(0 84% 60% / 0.08)',
                                        border: '1px solid hsl(0 84% 60% / 0.15)',
                                        color: 'hsl(0 84% 60%)',
                                        display: 'flex',
                                        alignItems: 'center',
                                        justifyContent: 'center',
                                        cursor: 'pointer',
                                        transition: 'all 0.15s',
                                      }}
                                      onMouseEnter={(e) =>
                                        (e.currentTarget.style.background = 'hsl(0 84% 60% / 0.16)')
                                      }
                                      onMouseLeave={(e) =>
                                        (e.currentTarget.style.background = 'hsl(0 84% 60% / 0.08)')
                                      }
                                    >
                                      <X size={12} />
                                    </button>
                                  </div>
                                </div>
                              );
                            })}

                            {/* Totals footer */}
                            <div
                              style={{
                                marginTop: '8px',
                                padding: '12px',
                                borderRadius: '10px',
                                background:
                                  'linear-gradient(135deg, hsl(var(--brand) / 0.06), hsl(142 71% 45% / 0.06))',
                                border: '1px solid hsl(var(--brand) / 0.12)',
                              }}
                            >
                              <div
                                style={{
                                  display: 'grid',
                                  gridTemplateColumns: '1fr 1fr',
                                  gap: '8px',
                                }}
                              >
                                <div>
                                  <div
                                    style={{
                                      fontSize: '10px',
                                      fontWeight: 700,
                                      color: 'hsl(var(--text-muted))',
                                    }}
                                  >
                                    Peso Total
                                  </div>
                                  <div
                                    style={{ fontSize: '16px', fontWeight: 900, color: '#10b981' }}
                                  >
                                    {pesoTotal.toLocaleString('pt-BR')} kg
                                  </div>
                                </div>
                                <div>
                                  <div
                                    style={{
                                      fontSize: '10px',
                                      fontWeight: 700,
                                      color: 'hsl(var(--text-muted))',
                                    }}
                                  >
                                    Total Arrobas
                                  </div>
                                  <div
                                    style={{
                                      fontSize: '16px',
                                      fontWeight: 900,
                                      color: 'hsl(var(--brand))',
                                    }}
                                  >
                                    {porArroba ? `${arrobasTotal} @` : '---'}
                                  </div>
                                </div>
                                <div>
                                  <div
                                    style={{
                                      fontSize: '10px',
                                      fontWeight: 700,
                                      color: 'hsl(var(--text-muted))',
                                    }}
                                  >
                                    Média por Animal
                                  </div>
                                  <div
                                    style={{
                                      fontSize: '14px',
                                      fontWeight: 800,
                                      color: 'hsl(var(--text-main))',
                                    }}
                                  >
                                    {animaisSelecionados.length > 0
                                      ? (pesoTotal / animaisSelecionados.length).toFixed(0)
                                      : '0'}{' '}
                                    kg
                                  </div>
                                </div>
                                <div>
                                  <div
                                    style={{
                                      fontSize: '10px',
                                      fontWeight: 700,
                                      color: 'hsl(var(--text-muted))',
                                    }}
                                  >
                                    {carga.transferencia
                                      ? 'Valor Est. (transferência)'
                                      : porArroba
                                        ? `Valor Est. (R$ ${carga.preco.toLocaleString('pt-BR')}/@)`
                                        : 'Valor Est.'}
                                  </div>
                                  <div
                                    style={{
                                      fontSize: '14px',
                                      fontWeight: 800,
                                      color: 'hsl(var(--text-main))',
                                    }}
                                  >
                                    R${' '}
                                    {parseFloat(valorEstimado).toLocaleString('pt-BR', {
                                      minimumFractionDigits: 0,
                                      maximumFractionDigits: 0,
                                    })}
                                  </div>
                                </div>
                              </div>
                            </div>
                          </>
                        )}
                      </div>
                    </div>
                  </div>
                </div>
              </div>
            )}

            {currentStep === 2 && (
              <div
                style={{ flex: 1, display: 'flex', flexDirection: 'column', overflow: 'hidden' }}
              >
                <div
                  style={{
                    padding: '20px 24px',
                    borderBottom: '1px solid hsl(var(--border))',
                    flexShrink: 0,
                  }}
                >
                  <h3
                    style={{
                      fontSize: '15px',
                      fontWeight: 800,
                      margin: '0',
                      color: 'hsl(var(--text-main))',
                    }}
                  >
                    2. Documentação e Destino (GTA)
                  </h3>
                  <p
                    style={{
                      fontSize: '12px',
                      color: 'hsl(var(--text-muted))',
                      margin: '4px 0 0 0',
                    }}
                  >
                    Emissão de GTA e NFe
                  </p>
                </div>
                <div
                  style={{
                    flex: 1,
                    overflowY: 'auto',
                    padding: '24px',
                    display: 'flex',
                    flexDirection: 'column',
                    gap: '24px',
                    background: 'hsl(var(--bg-main))',
                  }}
                >
                  {/* Summary card */}
                  <div
                    style={{
                      padding: '16px 20px',
                      borderRadius: '14px',
                      background:
                        'linear-gradient(135deg, hsl(var(--brand) / 0.06), hsl(142 71% 45% / 0.06))',
                      border: '1px solid hsl(var(--brand) / 0.15)',
                      display: 'flex',
                      gap: '24px',
                      flexWrap: 'wrap',
                      alignItems: 'center',
                    }}
                  >
                    <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
                      <CheckCircle2 size={18} style={{ color: '#10b981', flexShrink: 0 }} />
                      <span
                        style={{
                          fontSize: '13px',
                          fontWeight: 700,
                          color: 'hsl(var(--text-main))',
                        }}
                      >
                        {isEdit ? (
                          <>
                            <strong>{initialData?.animais_qtd ?? 0}</strong> animais no romaneio
                          </>
                        ) : (
                          <>
                            <strong>{animaisSelecionados.length}</strong> animais selecionados
                          </>
                        )}
                      </span>
                    </div>
                    {isEdit ? (
                      <div
                        style={{
                          fontSize: '12px',
                          fontWeight: 600,
                          color: 'hsl(var(--text-muted))',
                          flex: 1,
                          minWidth: '220px',
                        }}
                      >
                        {emTransito
                          ? 'Em trânsito: só NF-e, transporte e observações podem ser alterados.'
                          : 'Animais, preço e valor não são editáveis. Para mudar a carga, cancele este romaneio e refaça o embarque.'}
                      </div>
                    ) : (
                      <>
                        <div
                          style={{
                            fontSize: '13px',
                            fontWeight: 700,
                            color: 'hsl(var(--text-muted))',
                          }}
                        >
                          Peso total:{' '}
                          <strong style={{ color: '#10b981' }}>
                            {pesoTotal.toLocaleString('pt-BR')} kg
                          </strong>
                        </div>
                        <div
                          style={{
                            fontSize: '13px',
                            fontWeight: 700,
                            color: 'hsl(var(--text-muted))',
                          }}
                        >
                          Arrobas:{' '}
                          <strong style={{ color: 'hsl(var(--brand))' }}>
                            {porArroba ? `${arrobasTotal} @` : '---'}
                          </strong>
                        </div>
                      </>
                    )}
                    <div
                      style={{
                        marginLeft: 'auto',
                        fontSize: '13px',
                        fontWeight: 700,
                        color: 'hsl(var(--text-muted))',
                      }}
                    >
                      Valor estimado:{' '}
                      <strong style={{ color: 'hsl(var(--text-main))', fontSize: '15px' }}>
                        R${' '}
                        {(isEdit
                          ? Number(initialData?.valor_estimado || 0)
                          : parseFloat(valorEstimado)
                        ).toLocaleString('pt-BR', {
                          minimumFractionDigits: 2,
                          maximumFractionDigits: 2,
                        })}
                      </strong>
                    </div>
                  </div>

                  {/* SEÇÃO: Comprador */}
                  <div>
                    <div
                      style={{
                        fontSize: '11px',
                        fontWeight: 800,
                        color: 'hsl(var(--text-muted))',
                        marginBottom: '14px',
                        display: 'flex',
                        alignItems: 'center',
                        gap: '8px',
                      }}
                    >
                      <User size={13} /> Comprador / Destinatário
                    </div>
                    <div className="tauze-input-grid grid-col-3">
                      <div className="tauze-field-group">
                        <label className="tauze-label">
                          {formData.tipo_destino === 'TRANSFERENCIA'
                            ? 'Nome de quem recebe'
                            : 'Nome do Comprador'}{' '}
                          <span style={{ color: '#ef4444' }}>*</span>
                        </label>
                        <input
                          className="tauze-input"
                          type="text"
                          list="romaneio-compradores"
                          autoComplete="off"
                          placeholder="Nome ou razão social"
                          value={formData.comprador}
                          onChange={(e) => aoDigitarComprador(e.target.value)}
                          disabled={emTransito}
                          required
                        />
                        <datalist id="romaneio-compradores">
                          {compradores.map((c) => (
                            <option key={c.id} value={c.nome}>
                              {c.cnpj_cpf || ''}
                            </option>
                          ))}
                        </datalist>
                        {podeCadastrarComprador && (
                          <label
                            style={{
                              display: 'flex',
                              alignItems: 'center',
                              gap: '6px',
                              fontSize: '11px',
                              marginTop: '4px',
                              color: 'hsl(var(--text-muted))',
                              cursor: 'pointer',
                            }}
                          >
                            <input
                              type="checkbox"
                              checked={cadastrarComprador}
                              onChange={(e) => setCadastrarComprador(e.target.checked)}
                            />
                            Salvar no cadastro de clientes para os próximos embarques
                          </label>
                        )}
                        {compradorConhecido && (
                          <span
                            style={{
                              fontSize: '11px',
                              color: 'hsl(142 71% 35%)',
                              marginTop: '4px',
                            }}
                          >
                            Cliente já cadastrado
                          </span>
                        )}
                      </div>
                      <div className="tauze-field-group">
                        <label className="tauze-label">CPF / CNPJ</label>
                        <input
                          className="tauze-input"
                          type="text"
                          placeholder="000.000.000-00 ou 00.000.000/0001-00"
                          value={formData.comprador_cnpj}
                          onChange={(e) =>
                            setFormData({ ...formData, comprador_cnpj: e.target.value })
                          }
                          disabled={emTransito}
                        />
                      </div>
                      <div className="tauze-field-group">
                        <label className="tauze-label">
                          <MapPin size={13} /> Destino / Propriedade{' '}
                          <span style={{ color: '#ef4444' }}>*</span>
                        </label>
                        <input
                          className="tauze-input"
                          type="text"
                          placeholder="Ex: Frigorífico ABC, Fazenda Boa Vista"
                          value={formData.destino}
                          onChange={(e) => setFormData({ ...formData, destino: e.target.value })}
                          disabled={emTransito}
                        />
                      </div>
                      <div className="tauze-field-group">
                        <label className="tauze-label">
                          <Truck size={13} /> Tipo de destino
                        </label>
                        <select
                          className="tauze-input"
                          value={formData.tipo_destino}
                          onChange={(e) =>
                            trocarTipoDestino(e.target.value as FormData['tipo_destino'])
                          }
                          style={{ cursor: tipoDestinoTravado ? 'not-allowed' : 'pointer' }}
                          disabled={tipoDestinoTravado}
                        >
                          {isEdit && !initialData?.tipo_destino && (
                            <option value="" disabled>
                              Selecione (romaneio antigo)…
                            </option>
                          )}
                          <option value="ABATE">Abate (frigorífico)</option>
                          <option value="VENDA">Venda (animal vivo)</option>
                          <option value="TRANSFERENCIA">Transferência (sem venda)</option>
                        </select>
                      </div>
                      {formData.tipo_destino === 'TRANSFERENCIA' && (
                        <div className="tauze-field-group">
                          <label className="tauze-label">
                            <MapPin size={13} /> Fazenda de destino
                          </label>
                          <select
                            className="tauze-input"
                            value={
                              destinoExterno ? DESTINO_EXTERNO : formData.fazenda_destino_id || ''
                            }
                            onChange={(e) =>
                              setFormData({ ...formData, fazenda_destino_id: e.target.value })
                            }
                            style={{ cursor: 'pointer' }}
                          >
                            <option value="">
                              {fazendasCarregadas
                                ? 'Selecione a fazenda que recebe os animais…'
                                : 'Carregando fazendas…'}
                            </option>
                            {fazendasDestino.map((f) => (
                              <option key={f.id} value={f.id}>
                                {f.nome}
                              </option>
                            ))}
                            <option value={DESTINO_EXTERNO}>
                              Propriedade de terceiro (fora do sistema)
                            </option>
                          </select>
                          <span
                            style={{
                              fontSize: '11px',
                              marginTop: '4px',
                              color: 'hsl(var(--text-muted))',
                            }}
                          >
                            {destinoExterno
                              ? 'Na chegada, os animais saem do rebanho como transferidos.'
                              : 'Na chegada, os animais passam para o rebanho dessa fazenda.'}
                          </span>
                        </div>
                      )}
                      {destinoExterno && !isEdit && (
                        <div className="tauze-field-group">
                          <label className="tauze-label" htmlFor="romaneio-municipio-destino">
                            <MapPin size={13} /> Município / UF{' '}
                            <span style={{ color: '#ef4444' }}>*</span>
                          </label>
                          <input
                            id="romaneio-municipio-destino"
                            className="tauze-input"
                            type="text"
                            placeholder="Ex: Uberaba/MG"
                            value={formData.municipio_destino || ''}
                            onChange={(e) =>
                              setFormData({ ...formData, municipio_destino: e.target.value })
                            }
                          />
                        </div>
                      )}
                    </div>
                  </div>

                  {/* SEÇÃO: Documentação Fiscal */}
                  <div>
                    <div
                      style={{
                        fontSize: '11px',
                        fontWeight: 800,
                        color: 'hsl(var(--text-muted))',
                        marginBottom: '14px',
                        display: 'flex',
                        alignItems: 'center',
                        gap: '8px',
                      }}
                    >
                      <FileText size={13} /> Documentação Fiscal e GTA
                    </div>

                    {/* GTA obrigatória warning */}
                    <div
                      style={{
                        padding: '10px 14px',
                        borderRadius: '10px',
                        background: 'hsl(38 92% 50% / 0.08)',
                        border: '1px solid hsl(38 92% 50% / 0.2)',
                        display: 'flex',
                        alignItems: 'center',
                        gap: '10px',
                        marginBottom: '14px',
                      }}
                    >
                      <AlertTriangle
                        size={15}
                        style={{ color: 'hsl(38 92% 50%)', flexShrink: 0 }}
                      />
                      <span
                        style={{
                          fontSize: '12px',
                          fontWeight: 600,
                          color: 'hsl(var(--text-main))',
                        }}
                      >
                        A <strong>GTA (Guia de Trânsito Animal)</strong> é exigência legal e deve
                        ser emitida no órgão estadual de defesa agropecuária (e-GTA) antes do
                        embarque. Informe o número aqui: o campo é obrigatório para confirmar o
                        romaneio.
                      </span>
                    </div>

                    <div className="tauze-input-grid grid-col-3">
                      <div className="tauze-field-group">
                        <label className="tauze-label">
                          <Hash size={13} /> Nº GTA <span style={{ color: '#ef4444' }}>*</span>
                        </label>
                        <input
                          className="tauze-input"
                          type="text"
                          placeholder="Ex: 2024000123"
                          value={formData.gta_numero}
                          onChange={(e) => setFormData({ ...formData, gta_numero: e.target.value })}
                          disabled={emTransito}
                          style={{
                            borderColor: !formData.gta_numero ? 'hsl(38 92% 50% / 0.5)' : undefined,
                          }}
                        />
                      </div>
                      <div className="tauze-field-group">
                        <label className="tauze-label">Série GTA</label>
                        <input
                          className="tauze-input"
                          type="text"
                          placeholder="Ex: A"
                          value={formData.gta_serie}
                          onChange={(e) => setFormData({ ...formData, gta_serie: e.target.value })}
                          disabled={emTransito}
                        />
                      </div>
                      <div className="tauze-field-group">
                        <label className="tauze-label" htmlFor="gta-validade">
                          Validade da GTA
                        </label>
                        <input
                          id="gta-validade"
                          className="tauze-input"
                          type="date"
                          value={formData.gta_validade}
                          onChange={(e) =>
                            setFormData({ ...formData, gta_validade: e.target.value })
                          }
                          disabled={emTransito}
                        />
                      </div>
                      <div className="tauze-field-group">
                        <label className="tauze-label">
                          Nº NF-e de Saída
                          <span
                            style={{
                              fontSize: '10px',
                              color: 'hsl(var(--text-muted))',
                              marginLeft: '4px',
                            }}
                          >
                            (opcional)
                          </span>
                        </label>
                        <input
                          className="tauze-input"
                          type="text"
                          placeholder="Nº emitido na SEFAZ"
                          value={formData.nfe_numero}
                          onChange={(e) => setFormData({ ...formData, nfe_numero: e.target.value })}
                        />
                      </div>
                    </div>
                  </div>

                  {/* SEÇÃO: Transporte */}
                  <div>
                    <div
                      style={{
                        fontSize: '11px',
                        fontWeight: 800,
                        color: 'hsl(var(--text-muted))',
                        marginBottom: '14px',
                        display: 'flex',
                        alignItems: 'center',
                        gap: '8px',
                      }}
                    >
                      <Truck size={13} /> Transporte
                    </div>
                    <div className="tauze-input-grid grid-col-3">
                      <div className="tauze-field-group">
                        <label className="tauze-label">Placa do Veículo</label>
                        <input
                          className="tauze-input"
                          type="text"
                          placeholder="ABC-1D23"
                          value={formData.placa_veiculo}
                          onChange={(e) =>
                            setFormData({
                              ...formData,
                              placa_veiculo: e.target.value.toUpperCase(),
                            })
                          }
                          style={{
                            fontWeight: 800,
                          }}
                        />
                      </div>
                      <div className="tauze-field-group">
                        <label className="tauze-label">Tipo de Veículo</label>
                        <select
                          className="tauze-input"
                          value={formData.tipo_veiculo}
                          onChange={(e) =>
                            setFormData({ ...formData, tipo_veiculo: e.target.value })
                          }
                        >
                          <option value="TRUCK">Truck (3 eixos)</option>
                          <option value="CARRETA">Carreta</option>
                          <option value="BITREM">Bitrem</option>
                          <option value="RODOTREM">Rodotrem</option>
                          <option value="OUTRO">Outro</option>
                        </select>
                      </div>
                      <div className="tauze-field-group">
                        <label className="tauze-label">
                          <User size={13} /> Motorista
                        </label>
                        <input
                          className="tauze-input"
                          type="text"
                          placeholder="Nome do motorista"
                          value={formData.motorista}
                          onChange={(e) => setFormData({ ...formData, motorista: e.target.value })}
                        />
                      </div>
                    </div>
                  </div>

                  {/* Frete do embarque (PCT-16): lançado na Frota, ligado a este romaneio */}
                  {isEdit && <FreteVinculado romaneioId={initialData?.id} />}

                  {/* SEÇÃO: Financeiro e Data */}
                  <div>
                    <div
                      style={{
                        fontSize: '11px',
                        fontWeight: 800,
                        color: 'hsl(var(--text-muted))',
                        marginBottom: '14px',
                        display: 'flex',
                        alignItems: 'center',
                        gap: '8px',
                      }}
                    >
                      <DollarSign size={13} /> Financeiro e Data
                    </div>
                    <div className="tauze-input-grid grid-col-3">
                      <div className="tauze-field-group">
                        <label className="tauze-label">
                          <Calendar size={13} /> Data do Embarque{' '}
                          <span style={{ color: '#ef4444' }}>*</span>
                        </label>
                        <DateInput
                          className="tauze-input"
                          type="date"
                          value={formData.data_embarque}
                          onChange={(e: any) =>
                            setFormData({ ...formData, data_embarque: e.target.value })
                          }
                          disabled={emTransito}
                          required
                        />
                      </div>
                      <div className="tauze-field-group">
                        <label className="tauze-label">
                          <Scale size={13} />{' '}
                          {formData.tipo_destino === 'VENDA' && !carga.usaCategoria
                            ? rotuloDoPreco(formaDaVenda)
                            : 'Preço por Arroba (R$/@)'}
                        </label>
                        {formData.tipo_destino === 'VENDA' && !isEdit && !carga.usaCategoria && (
                          <div
                            style={{ display: 'flex', gap: 6, flexWrap: 'wrap', marginBottom: 6 }}
                          >
                            {(['ARROBA', 'KG', 'CABECA', 'TOTAL'] as FormaNegociacao[])
                              .filter((fp) => fp !== 'ARROBA' || porArroba)
                              .map((fp) => (
                                <button
                                  key={fp}
                                  type="button"
                                  className="glass-btn secondary"
                                  aria-pressed={formaDaVenda === fp}
                                  onClick={() => setFormaPreco(fp)}
                                  style={{
                                    padding: '4px 10px',
                                    borderRadius: 999,
                                    fontSize: 12,
                                    border: '1px solid var(--border-color, #334155)',
                                    background:
                                      formaDaVenda === fp
                                        ? 'var(--primary, #16a34a)'
                                        : 'transparent',
                                    color: formaDaVenda === fp ? '#fff' : 'inherit',
                                  }}
                                >
                                  {FORMA_NEGOCIACAO_LABEL[fp]}
                                </button>
                              ))}
                          </div>
                        )}
                        <CampoMoeda
                          className="tauze-input"
                          min="0"
                          placeholder={
                            formData.tipo_destino === 'VENDA' && formaDaVenda !== 'ARROBA'
                              ? 'Preço combinado'
                              : 'Preço combinado (R$/@)'
                          }
                          value={formData.preco_por_arroba}
                          onChange={(e) =>
                            setFormData({ ...formData, preco_por_arroba: e.target.value })
                          }
                          disabled={isEdit || carga.transferencia || carga.usaCategoria}
                        />
                        {!isEdit &&
                          !carga.transferencia &&
                          (carga.porCategoria.linhas.length > 1 || usarPrecoCategoria) && (
                            <label
                              style={{
                                display: 'flex',
                                alignItems: 'center',
                                gap: 6,
                                fontSize: 11,
                                marginTop: 6,
                                cursor: 'pointer',
                              }}
                            >
                              <input
                                type="checkbox"
                                checked={usarPrecoCategoria}
                                onChange={(e) => setUsarPrecoCategoria(e.target.checked)}
                              />
                              Preço diferente por categoria
                            </label>
                          )}
                        {formData.tipo_destino === 'ABATE' && !carga.usaCategoria && (
                          <ComparativoCepea
                            preco={Number(formData.preco_por_arroba)}
                            base="carcaca"
                            verbo="vendeu"
                            especieId={especieId}
                          />
                        )}
                      </div>
                      <div
                        style={{
                          padding: '12px 16px',
                          borderRadius: '10px',
                          background: 'hsl(var(--bg-card))',
                          border: '1px solid hsl(var(--border))',
                          display: 'flex',
                          flexDirection: 'column',
                          justifyContent: 'center',
                          gap: '4px',
                        }}
                      >
                        <span
                          style={{
                            fontSize: '10px',
                            fontWeight: 700,
                            color: 'hsl(var(--text-muted))',
                          }}
                        >
                          Valor Total Estimado
                        </span>
                        <span
                          style={{
                            fontSize: '20px',
                            fontWeight: 900,
                            color: 'hsl(var(--text-main))',
                          }}
                        >
                          R${' '}
                          {(isEdit
                            ? Number(initialData?.valor_estimado || 0)
                            : parseFloat(valorEstimado)
                          ).toLocaleString('pt-BR', {
                            minimumFractionDigits: 2,
                            maximumFractionDigits: 2,
                          })}
                        </span>
                        {isEdit ? (
                          <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                            Calculado no embarque — não muda na edição.
                          </span>
                        ) : (
                          <>
                            <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                              {contaDaNegociacao(
                                carga.forma,
                                carga.usaCategoria
                                  ? carga.preco
                                  : parseFloat(formData.preco_por_arroba || '0'),
                                {
                                  arrobas: carga.arrobas,
                                  pesoKg: carga.pesoEntrega,
                                  cabecas: animaisSelecionados.length,
                                }
                              )}
                              {carga.usaCategoria ? ' (médio)' : ''}
                            </span>
                            <span style={{ fontSize: '10px', color: 'hsl(var(--text-muted))' }}>
                              {carga.transferencia
                                ? 'Transferência entre fazendas do grupo: sem preço nem valor de venda'
                                : carga.abate
                                  ? `@ de carcaça · rend. ${rendimentoCarcacaPct}% · quebra ${quebraEmbarquePct}% (≈ ${Math.round(carga.pesoEntrega).toLocaleString('pt-BR')} kg na entrega)`
                                  : carga.forma === 'ARROBA'
                                    ? `@ viva (${KG_VIVO_POR_ARROBA} kg) sobre o peso da balança da fazenda`
                                    : porArroba
                                      ? `equivale a R$ ${decimal(carga.preco, 2)}/@ viva (${arrobasTotal} @)`
                                      : 'Sobre o peso da balança da fazenda'}
                            </span>
                          </>
                        )}
                      </div>
                    </div>
                  </div>

                  {carga.usaCategoria && (
                    <div
                      style={{
                        display: 'flex',
                        flexDirection: 'column',
                        gap: 8,
                        padding: '12px 14px',
                        borderRadius: 10,
                        border: '1px solid hsl(var(--border))',
                        background: 'hsl(var(--bg-card))',
                      }}
                    >
                      <span
                        style={{
                          fontSize: 10,
                          fontWeight: 700,
                          color: 'hsl(var(--text-muted))',
                        }}
                      >
                        Preço por categoria (R$/@)
                      </span>
                      {carga.porCategoria.linhas.map((l) => (
                        <div
                          key={l.categoria}
                          style={{ display: 'flex', alignItems: 'center', gap: 10 }}
                        >
                          <span style={{ flex: 1, fontSize: 13, fontWeight: 700 }}>
                            {l.categoria}
                            <span
                              style={{
                                fontWeight: 400,
                                color: 'hsl(var(--text-muted))',
                                marginLeft: 8,
                              }}
                            >
                              {l.qtd} cab. · {decimal(l.arrobas, 1)} @
                            </span>
                          </span>
                          <CampoMoeda
                            className="tauze-input"
                            style={{ width: 120 }}
                            min="0"
                            aria-label={`Preço por arroba — ${l.categoria}`}
                            placeholder="R$/@"
                            value={precosCategoria[l.categoria] ?? ''}
                            onChange={(e) =>
                              setPrecosCategoria((prev) => ({
                                ...prev,
                                [l.categoria]: e.target.value,
                              }))
                            }
                          />
                        </div>
                      ))}
                      <span style={{ fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                        {carga.porCategoria.completo
                          ? `Preço médio ponderado: R$ ${carga.porCategoria.precoMedio.toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}/@ (é o que fica gravado no romaneio; o detalhe por categoria vai nas observações).`
                          : 'Informe o preço de todas as categorias.'}
                      </span>
                    </div>
                  )}

                  {/* Observações */}
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <FileText size={13} /> Observações
                    </label>
                    <textarea
                      className="tauze-input tauze-textarea"
                      placeholder="Informações adicionais sobre o embarque..."
                      value={formData.observacoes}
                      onChange={(e) => setFormData({ ...formData, observacoes: e.target.value })}
                      style={{ minHeight: '72px', resize: 'vertical' }}
                    />
                  </div>
                </div>
              </div>
            )}
          </div>
        </div>

        {/* Modal Footer inside SidePanel removed */}
      </div>
    </SidePanel>
  );
};

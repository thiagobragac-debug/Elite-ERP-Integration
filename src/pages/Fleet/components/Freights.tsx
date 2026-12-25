import { arrobasDeCarcaca, rendimentoDaEspecie, vendePorArroba } from '../../../constants/especies';
import { concordar } from '../../../lib/concordar';
import React, { useEffect, useMemo, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import toast from 'react-hot-toast';
import { BarChart3, Check, Edit3, Plus, Trash2, Truck } from 'lucide-react';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { CampoNumero, CampoMoeda } from '../../../components/Form/CampoNumero';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import {
  ContaPagarCampos,
  faltaNaContaPagar,
  type DadosContaPagar,
} from '../../../components/Forms/ContaPagarCampos';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { formatDateBR, getTodayStr } from '../../../utils/date';
import { usaKm } from '../../../utils/manutencaoFrota';
import { usePermissions } from '../../../hooks/usePermissions';
import { useParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';
import { useOperators } from '../hooks/useOperators';
import { FreightReport } from './FreightReport';
import {
  BASES_COBRANCA,
  TIPOS_FRETE,
  useFreights,
  type BaseCobranca,
  type DadosFrete,
  type Frete,
  type OrigemFrete,
  type TipoFrete,
} from '../hooks/useFreights';

const brl = (n: number) => n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
const num = (n: number) => n.toLocaleString('pt-BR', { maximumFractionDigits: 1 });
const mesBR = (iso: string) => {
  const [a, m] = iso.slice(0, 7).split('-');
  return `${m}/${a}`;
};
const somaDias = (iso: string, dias: number) => {
  const d = new Date(`${iso}T12:00:00`);
  d.setDate(d.getDate() + dias);
  return d.toISOString().slice(0, 10);
};

const COR_TIPO: Record<TipoFrete, string> = {
  COMPRA: '#3b82f6',
  VENDA: '#f59e0b',
  INTERNO: '#10b981',
  PRESTACAO: '#8b5cf6',
};

/**
 * Fretes: A) compra e venda de animais, B) caminhão próprio movimentando a operação e
 * C) serviço prestado a terceiros. O caminhão próprio gera apontamento de uso (custo da máquina
 * congelado no dia); a transportadora de fora gera conta a pagar; o serviço a terceiros gera conta
 * a receber. O custo de compra e interno vai para os animais do lote; o de venda é despesa de venda.
 */
export const Freights: React.FC = () => {
  const { fretes, cpv, opcoes, opcoesProntas, loading, salvar, salvando, excluir, vencimentos } =
    useFreights();
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  // o servidor exige a permissão de fretes além da geral; prestação a terceiros gera conta a receber
  const podeEscrever = can('frota', 'write') && can('frota_fretes', 'write');
  const podeExcluir = can('frota', 'delete') && can('frota_fretes', 'delete');
  const podeNoTipo = (f: Frete, acao: 'write' | 'delete') =>
    f.tipo !== 'PRESTACAO' || can('financeiro', acao);

  const [aberto, setAberto] = useState(false);
  const [emEdicao, setEmEdicao] = useState<{
    f: Frete;
    venc: Awaited<ReturnType<typeof vencimentos>>;
  } | null>(null);
  const [chave, setChave] = useState(0);
  const [relatorio, setRelatorio] = useState(false);
  // "Lançar frete na Frota" da compra ou do romaneio abre o formulário com a origem já escolhida
  const [origemInicial, setOrigemInicial] = useState<{ compra?: string; romaneio?: string }>({});
  const [params, setParams] = useSearchParams();
  const compraUrl = params.get('frete_compra');
  const romaneioUrl = params.get('frete_romaneio');

  useEffect(() => {
    if ((!compraUrl && !romaneioUrl) || !podeEscrever || !opcoesProntas) {
      return;
    }
    queueMicrotask(() => {
      setEmEdicao(null);
      setOrigemInicial({ compra: compraUrl || undefined, romaneio: romaneioUrl || undefined });
      setChave((n) => n + 1);
      setAberto(true);
      setParams(
        (p) => {
          const n = new URLSearchParams(p);
          n.delete('frete_compra');
          n.delete('frete_romaneio');
          return n;
        },
        { replace: true }
      );
    });
  }, [compraUrl, romaneioUrl, podeEscrever, opcoesProntas, setParams]);

  const mesAtual = getTodayStr().slice(0, 7);
  const resumo = useMemo(() => {
    const doMes = fretes.filter((f) => String(f.data).slice(0, 7) === mesAtual);
    const custo = doMes.reduce((a, f) => a + Number(f.custo_total || 0), 0);
    const prest = doMes.filter((f) => f.tipo === 'PRESTACAO');
    return {
      qtd: doMes.length,
      custo,
      receita: prest.reduce((a, f) => a + Number(f.valor_cobrado || 0), 0),
      margem: prest.reduce((a, f) => a + Number(f.margem || 0), 0),
    };
  }, [fretes, mesAtual]);

  const novo = () => {
    setEmEdicao(null);
    setOrigemInicial({});
    setChave((n) => n + 1);
    setAberto(true);
  };

  const editar = async (f: Frete) => {
    const venc = await vencimentos(f);
    setOrigemInicial({});
    setEmEdicao({ f, venc });
    setChave((n) => n + 1);
    setAberto(true);
  };

  const apagar = async (f: Frete) => {
    const ok = await confirm({
      title: 'Excluir frete',
      description: `${TIPOS_FRETE[f.tipo].rotulo} · ${f.origem} → ${f.destino} · ${formatDateBR(f.data)}. O apontamento do caminhão e os títulos em aberto deste frete também são excluídos.`,
      confirmText: 'Excluir',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (ok) {
      excluir(f.id);
    }
  };

  if (relatorio) {
    return <FreightReport onVoltar={() => setRelatorio(false)} />;
  }

  return (
    <div className="freights">
      <div
        style={{
          display: 'flex',
          flexWrap: 'wrap',
          alignItems: 'center',
          gap: '16px',
          marginBottom: '16px',
        }}
      >
        <div
          style={{ flex: 1, minWidth: '240px', fontSize: '13px', color: 'hsl(var(--text-muted))' }}
        >
          Fretes de animais (compra e venda), do caminhão próprio e de serviço a terceiros.
          <strong style={{ color: 'hsl(var(--text-main))' }}>
            {concordar(
              ` Este mês: ${resumo.qtd} frete(s) · custo ${brl(resumo.custo)}${
                resumo.receita > 0
                  ? ` · cobrado ${brl(resumo.receita)} · margem ${brl(resumo.margem)}`
                  : ''
              }`
            )}
          </strong>
        </div>
        <button type="button" className="secondary-btn" onClick={() => setRelatorio(true)}>
          <BarChart3 size={16} /> Relatório
        </button>
        {podeEscrever && (
          <button type="button" className="primary-btn" onClick={novo}>
            <Plus size={16} /> Novo frete
          </button>
        )}
      </div>

      {cpv.length > 0 && (
        <div
          style={{
            marginBottom: '20px',
            border: '1px solid hsl(var(--border))',
            borderRadius: '12px',
            overflow: 'hidden',
          }}
        >
          <div
            style={{
              padding: '10px 14px',
              fontWeight: 800,
              fontSize: '13px',
              background: 'hsl(var(--bg-main))',
            }}
          >
            Custo dos animais vendidos (maquinário e frete, congelado no mês da baixa)
          </div>
          <div style={{ overflowX: 'auto' }}>
            <table className="tabela-quadro">
              <thead>
                <tr style={{ textAlign: 'left', color: 'hsl(var(--text-muted))' }}>
                  <th style={{ padding: '8px 14px' }}>Mês</th>
                  <th style={{ textAlign: 'right' }}>Animais</th>
                  <th style={{ textAlign: 'right' }}>Maquinário</th>
                  <th style={{ textAlign: 'right' }}>Frete dos animais</th>
                  <th style={{ textAlign: 'right' }}>Despesa de venda</th>
                  <th style={{ textAlign: 'right', padding: '8px 14px' }}>Total</th>
                </tr>
              </thead>
              <tbody>
                {cpv.map((c) => (
                  <tr key={c.mes} style={{ borderTop: '1px solid hsl(var(--border))' }}>
                    <td style={{ padding: '8px 14px' }}>{mesBR(String(c.mes))}</td>
                    <td style={{ textAlign: 'right' }}>{c.animais_baixados}</td>
                    <td style={{ textAlign: 'right' }}>{brl(Number(c.maquinario_vendidos))}</td>
                    <td style={{ textAlign: 'right' }}>
                      {brl(Number(c.frete_compra_interno_vendidos))}
                    </td>
                    <td style={{ textAlign: 'right' }}>{brl(Number(c.despesa_frete_venda))}</td>
                    <td style={{ textAlign: 'right', padding: '8px 14px', fontWeight: 700 }}>
                      {brl(Number(c.cpv_total))}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}

      <ModernTable
        data={fretes}
        loading={loading}
        hideHeader={true}
        emptyState={
          <EmptyState
            title="Nenhum frete lançado"
            description="Lance o frete de compra ou venda de animais, o uso do caminhão próprio ou o serviço prestado a terceiros."
            actionLabel={podeEscrever ? 'Novo frete' : undefined}
            onAction={podeEscrever ? novo : undefined}
            icon={Truck}
          />
        }
        columns={[
          {
            header: 'Data',
            accessor: (f: Frete) => (
              <span style={{ fontSize: '12px' }}>{formatDateBR(f.data)}</span>
            ),
            align: 'center' as const,
          },
          {
            header: 'Tipo',
            accessor: (f: Frete) => (
              <span
                style={{
                  fontSize: '11px',
                  fontWeight: 800,
                  padding: '3px 10px',
                  borderRadius: '999px',
                  color: COR_TIPO[f.tipo],
                  background: `${COR_TIPO[f.tipo]}1f`,
                  whiteSpace: 'nowrap',
                }}
              >
                {TIPOS_FRETE[f.tipo].letra} · {TIPOS_FRETE[f.tipo].rotulo}
              </span>
            ),
            align: 'left' as const,
          },
          {
            header: 'Rota',
            accessor: (f: Frete) => (
              <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'left' }}>
                <span style={{ fontWeight: 700 }}>
                  {f.origem} → {f.destino}
                </span>
                <span className="sub-meta" style={{ fontSize: '11px' }}>
                  {f.origem_documento ? `${f.origem_documento} · ` : ''}
                  {f.lote_nome ? `Lote ${f.lote_nome}` : 'Sem lote'}
                  {f.cabecas ? ` · ${f.cabecas} cab.` : ''}
                  {f.maquina_nome ? ` · ${f.maquina_nome}` : ''}
                  {f.transportadora_nome ? ` · ${f.transportadora_nome}` : ''}
                  {f.cliente_nome ? ` · ${f.cliente_nome}` : ''}
                  {f.gta_numero ? ` · GTA ${f.gta_numero}` : ''}
                </span>
              </div>
            ),
            align: 'left' as const,
          },
          {
            header: 'Custo',
            accessor: (f: Frete) => (
              <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'center' }}>
                <span style={{ fontWeight: 700 }}>{brl(Number(f.custo_total))}</span>
                <span className="sub-meta" style={{ fontSize: '10px' }}>
                  {Number(f.custo_proprio) > 0 ? `próprio ${brl(Number(f.custo_proprio))}` : ''}
                  {Number(f.custo_proprio) > 0 && Number(f.valor_terceiro) > 0 ? ' · ' : ''}
                  {Number(f.valor_terceiro) > 0 ? `terceiro ${brl(Number(f.valor_terceiro))}` : ''}
                  {f.custo_por_cabeca ? ` · ${brl(Number(f.custo_por_cabeca))}/cab.` : ''}
                  {f.custo_por_arroba ? ` · ${brl(Number(f.custo_por_arroba))}/@` : ''}
                </span>
              </div>
            ),
            align: 'center' as const,
          },
          {
            header: 'Receita / margem',
            accessor: (f: Frete) =>
              f.tipo === 'PRESTACAO' ? (
                <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'center' }}>
                  <span style={{ fontWeight: 700 }}>{brl(Number(f.valor_cobrado))}</span>
                  <span
                    className="sub-meta"
                    style={{
                      fontSize: '10px',
                      color: Number(f.margem) < 0 ? '#ef4444' : '#10b981',
                    }}
                  >
                    margem {brl(Number(f.margem))}
                  </span>
                  {f.maquina_id && Number(f.custo_proprio) === 0 && (
                    <span
                      className="sub-meta"
                      style={{ fontSize: '10px', color: '#f59e0b' }}
                      title="Informe o custo por km da máquina para a margem descontar o custo do caminhão."
                    >
                      sem custo do caminhão
                    </span>
                  )}
                </div>
              ) : (
                <span className="sub-meta">—</span>
              ),
            align: 'center' as const,
          },
        ]}
        actions={(f: Frete) => (
          <div className="modern-actions">
            {podeEscrever && podeNoTipo(f, 'write') && (
              <button className="action-dot edit" title="Editar" onClick={() => editar(f)}>
                <Edit3 size={18} />
              </button>
            )}
            {podeExcluir && podeNoTipo(f, 'delete') && (
              <button className="action-dot delete" title="Excluir" onClick={() => apagar(f)}>
                <Trash2 size={18} />
              </button>
            )}
          </div>
        )}
      />

      <FreightForm
        key={`fr-${chave}`}
        isOpen={aberto}
        item={emEdicao?.f || null}
        venc={emEdicao?.venc || null}
        opcoes={opcoes}
        origemInicial={origemInicial}
        isSaving={salvando}
        onClose={() => setAberto(false)}
        onSubmit={(d) => {
          salvar(d, {
            onSuccess: () => setAberto(false),
            onError: async (err: any) => {
              if (!String(err?.message || '').startsWith('FRETE_POSSIVEL_DUPLICADO')) {
                return;
              }
              const ok = await confirm({
                title: 'Este frete já pode estar na compra',
                description:
                  'O lote escolhido tem uma compra recente com o frete já somado no custo dos animais. Lançar o mesmo frete aqui conta o valor duas vezes. É outro frete?',
                confirmText: 'Sim, é outro frete',
                cancelText: 'Voltar',
                variant: 'warning',
              });
              if (ok) {
                salvar({ ...d, confirma_outro_frete: true }, { onSuccess: () => setAberto(false) });
              }
            },
          });
        }}
      />
    </div>
  );
};

interface FormProps {
  isOpen: boolean;
  item: Frete | null;
  venc: { pagar: string; metodo: string; receber: string } | null;
  opcoes: {
    maquinas: any[];
    lotes: any[];
    transportadoras: { id: string; nome: string }[];
    clientes: { id: string; nome: string }[];
    compras: OrigemFrete[];
    romaneios: OrigemFrete[];
  };
  origemInicial: { compra?: string; romaneio?: string };
  isSaving: boolean;
  onClose: () => void;
  onSubmit: (d: DadosFrete) => void;
}

export const FreightForm: React.FC<FormProps> = ({
  isOpen,
  item,
  venc,
  opcoes,
  origemInicial,
  isSaving,
  onClose,
  onSubmit,
}) => {
  const { ativos: operadoresAtivos } = useOperators();
  const { rendimentoCarcacaPct } = useParametrosPecuaria();
  const inicial =
    opcoes.compras.find((c) => c.id === origemInicial.compra) ||
    opcoes.romaneios.find((r) => r.id === origemInicial.romaneio) ||
    null;
  const [tipo, setTipo] = useState<TipoFrete>(
    item?.tipo || (origemInicial.romaneio ? 'VENDA' : 'COMPRA')
  );
  const [data, setData] = useState(() => {
    const hoje = getTodayStr();
    const d = item?.data || (inicial?.data ? String(inicial.data).slice(0, 10) : hoje);
    return d > hoje ? hoje : d;
  });
  const [origemDocId, setOrigemDocId] = useState(
    item?.compra_id || item?.romaneio_id || origemInicial.compra || origemInicial.romaneio || ''
  );
  const [gta, setGta] = useState(item?.gta_numero || inicial?.gta || '');
  const [documento, setDocumento] = useState(item?.documento || '');
  const [base, setBase] = useState<BaseCobranca>(item?.base_cobranca || 'VIAGEM');
  const [km, setKm] = useState(item?.km ? String(item.km) : '');
  const [unitario, setUnitario] = useState(item?.valor_unitario ? String(item.valor_unitario) : '');
  const [origem, setOrigem] = useState(item?.origem || '');
  const [destino, setDestino] = useState(item?.destino || inicial?.destino || '');
  const [loteId, setLoteId] = useState(item?.lote_id || inicial?.lote_id || '');
  const [cabecas, setCabecas] = useState(String(item?.cabecas || inicial?.cabecas || ''));
  const [peso, setPeso] = useState(String(item?.peso_kg || inicial?.peso_kg || ''));
  const [maquinaId, setMaquinaId] = useState(item?.maquina_id || '');
  const [uso, setUso] = useState(item?.uso ? String(item.uso) : '');
  const [operador, setOperador] = useState(item?.operador || '');
  const [horasMotorista, setHorasMotorista] = useState(
    item?.horas_operador ? String(item.horas_operador) : ''
  );
  const [transpId, setTranspId] = useState(item?.transportadora_id || '');
  const [valorTerc, setValorTerc] = useState(
    item && Number(item.valor_terceiro) > 0 ? String(item.valor_terceiro) : ''
  );
  // frete de transportadora vai para o Financeiro, a prazo ou pago na hora; desmarcar é exceção (PCT-16)
  const [comTituloEscolha, setComTitulo] = useState(item ? !!venc?.pagar : true);
  // FRO-06: deixar o frete fora do Financeiro (só custo) é decisão de quem lança no Financeiro; os demais seguem a regra
  const { can: podeNoSistema } = usePermissions();
  const podeFinanceiro = podeNoSistema('financeiro', 'write');
  const comTitulo = podeFinanceiro ? comTituloEscolha : item ? !!venc?.pagar : true;
  const [contaPagar, setContaPagar] = useState<DadosContaPagar>({
    fornecedorId: '',
    vencimento: venc?.pagar || somaDias(getTodayStr(), 30),
    metodo: venc?.metodo || 'Boleto',
  });
  const [clienteId, setClienteId] = useState(item?.cliente_id || '');
  const [valorCobr, setValorCobr] = useState(
    item && Number(item.valor_cobrado) > 0 ? String(item.valor_cobrado) : ''
  );
  const [vencReceber, setVencReceber] = useState(venc?.receber || '');
  const [observacao, setObservacao] = useState(item?.observacao || '');

  const maquina = opcoes.maquinas.find((m) => m.id === maquinaId);
  const emKm = usaKm(maquina?.tipo_medidor);
  const prestacao = tipo === 'PRESTACAO';
  const origens = tipo === 'COMPRA' ? opcoes.compras : tipo === 'VENDA' ? opcoes.romaneios : [];
  const origemDoc = origens.find((o) => o.id === origemDocId) || null;
  const freteNaCompra = tipo === 'COMPRA' && !!origemDoc?.freteNaCompra;
  const especieId =
    origemDoc?.especie_id ?? opcoes.lotes.find((l: any) => l.id === loteId)?.especie_id;
  // prévia do total: o servidor refaz a conta (a arroba usa o rendimento de carcaça da fazenda)
  const qtdBase =
    base === 'KM'
      ? Number(km)
      : base === 'CABECA'
        ? Number(cabecas)
        : (arrobasDeCarcaca(
            Number(peso) * (rendimentoDaEspecie(rendimentoCarcacaPct, especieId) / 100),
            especieId
          ) ?? 0);
  const totalTerceiro =
    base === 'VIAGEM' ? Number(valorTerc) || 0 : Math.round(qtdBase * Number(unitario) * 100) / 100;

  const escolheOrigem = (id: string) => {
    setOrigemDocId(id);
    const o = origens.find((x) => x.id === id);
    if (o) {
      setCabecas(o.cabecas ? String(o.cabecas) : '');
      setGta(o.gta || '');
      if (o.lote_id) {
        setLoteId(o.lote_id);
      }
      if (o.peso_kg) {
        setPeso(String(o.peso_kg));
      }
      if (o.destino && !destino) {
        setDestino(o.destino);
      }
    }
  };

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    const terc = freteNaCompra ? 0 : totalTerceiro;
    const u = uso === '' ? null : Number(uso);
    const cobr = valorCobr === '' ? 0 : Number(valorCobr);
    if (!origem.trim() || !destino.trim()) {
      toast.error('Informe a origem e o destino do frete.');
      return;
    }
    if (!data || data > getTodayStr()) {
      toast.error('Informe uma data que não esteja no futuro.');
      return;
    }
    if (maquinaId && !(u && u > 0)) {
      toast.error(`Informe o uso do caminhão em ${emKm ? 'km' : 'horas'}.`);
      return;
    }
    if (!maquinaId && !(terc > 0)) {
      toast.error('Informe o custo: caminhão próprio (máquina e uso) ou valor da transportadora.');
      return;
    }
    if (!freteNaCompra && base !== 'VIAGEM' && Number(unitario) > 0 && !(terc > 0)) {
      toast.error(
        base === 'KM'
          ? 'Informe os km rodados.'
          : base === 'CABECA'
            ? 'Informe quantas cabeças foram transportadas.'
            : vendePorArroba(especieId)
              ? 'Informe o peso da carga para calcular as arrobas.'
              : 'Estes animais não são vendidos por arroba. Cobre por viagem, km ou cabeça.'
      );
      return;
    }
    const geraTitulo = terc > 0 && comTitulo;
    if (geraTitulo) {
      const falta = faltaNaContaPagar(
        { ...contaPagar, fornecedorId: transpId },
        'a transportadora'
      );
      if (falta) {
        toast.error(falta);
        return;
      }
    }
    if (prestacao) {
      if (!maquinaId) {
        toast.error('Serviço a terceiros usa o caminhão da fazenda: selecione a máquina.');
        return;
      }
      if (!clienteId || !(cobr > 0)) {
        toast.error('Informe o cliente e o valor cobrado.');
        return;
      }
    }
    onSubmit({
      id: item?.id,
      tipo,
      data,
      origem: origem.trim(),
      destino: destino.trim(),
      lote_id: prestacao ? null : loteId || null,
      cabecas: cabecas ? Number(cabecas) : null,
      peso_kg: peso ? Number(peso) : null,
      maquina_id: maquinaId || null,
      uso: maquinaId ? u : null,
      operador: operador || null,
      horas_operador:
        maquinaId && emKm && operador && horasMotorista ? Number(horasMotorista) : null,
      transportadora_id: transpId || null,
      valor_terceiro: terc,
      vencimento_pagar: geraTitulo && !contaPagar.aVista ? contaPagar.vencimento : null,
      metodo_pagamento: geraTitulo ? contaPagar.metodo : null,
      conta_bancaria_id: geraTitulo && contaPagar.aVista ? contaPagar.contaBancariaId : null,
      compra_id: tipo === 'COMPRA' ? origemDocId || null : null,
      romaneio_id: tipo === 'VENDA' ? origemDocId || null : null,
      gta_numero: prestacao ? null : gta || null,
      documento: documento || null,
      base_cobranca: freteNaCompra || !(terc > 0) ? 'VIAGEM' : base,
      km: km ? Number(km) : null,
      valor_unitario: base === 'VIAGEM' || !unitario ? null : Number(unitario),
      cliente_id: prestacao ? clienteId : null,
      valor_cobrado: prestacao ? cobr : 0,
      vencimento_receber: prestacao && vencReceber ? vencReceber : null,
      observacao: observacao || null,
    });
  };

  const sec = { marginBottom: 0 } as const;

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title={item ? 'Editar frete' : 'Novo frete'}
      subtitle={TIPOS_FRETE[tipo].ajuda}
      icon={Truck}
      loading={isSaving}
      submitLabel={item ? 'Salvar alterações' : 'Lançar frete'}
      iconSubmit={Check}
    >
      <section className="tauze-form-section" style={sec}>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Tipo de frete</label>
            <div
              style={{
                display: 'grid',
                gridTemplateColumns: 'repeat(auto-fit, minmax(150px, 1fr))',
                gap: '8px',
              }}
            >
              {(Object.keys(TIPOS_FRETE) as TipoFrete[]).map((t) => (
                <button
                  key={t}
                  type="button"
                  disabled={(!!item && item.tipo !== t) || (t === 'PRESTACAO' && !podeFinanceiro)}
                  title={
                    t === 'PRESTACAO' && !podeFinanceiro
                      ? 'Gera conta a receber: exige permissão no Financeiro'
                      : undefined
                  }
                  onClick={() => {
                    setTipo(t);
                    if (t !== tipo) {
                      setOrigemDocId('');
                    }
                  }}
                  style={{
                    textAlign: 'left',
                    padding: '10px 12px',
                    borderRadius: '12px',
                    cursor: item && item.tipo !== t ? 'not-allowed' : 'pointer',
                    opacity: item && item.tipo !== t ? 0.45 : 1,
                    border: `2px solid ${tipo === t ? COR_TIPO[t] : 'hsl(var(--border))'}`,
                    background: tipo === t ? `${COR_TIPO[t]}14` : 'transparent',
                    color: 'hsl(var(--text-main))',
                  }}
                >
                  <div style={{ fontWeight: 800, fontSize: '12px', color: COR_TIPO[t] }}>
                    {TIPOS_FRETE[t].letra}
                  </div>
                  <div style={{ fontWeight: 700, fontSize: '13px' }}>{TIPOS_FRETE[t].rotulo}</div>
                </button>
              ))}
            </div>
          </div>
          {(tipo === 'COMPRA' || tipo === 'VENDA') && (
            <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
              <label className="tauze-label">
                {tipo === 'COMPRA' ? 'De qual compra de animais' : 'De qual romaneio de embarque'}
              </label>
              <SearchableSelect
                value={origemDocId}
                onChange={(v: any) => escolheOrigem(v)}
                options={[
                  { value: '', label: 'Nenhum (frete solto)' },
                  ...origens.map((o) => ({ value: o.id, label: o.rotulo })),
                ]}
              />
              {freteNaCompra && (
                <div style={{ fontSize: '12px', color: '#d97706', marginTop: '6px' }}>
                  O frete desta compra já está no custo dos animais. Lance aqui só o caminhão
                  próprio.
                </div>
              )}
            </div>
          )}
          <div className="tauze-field-group">
            <label className="tauze-label">Data</label>
            <input
              className="tauze-input"
              type="date"
              max={getTodayStr()}
              value={data}
              onChange={(e) => setData(e.target.value)}
            />
          </div>
          {!prestacao ? (
            <div className="tauze-field-group">
              <label className="tauze-label">Lote (opcional)</label>
              <SearchableSelect
                value={loteId}
                onChange={(v: any) => setLoteId(v)}
                options={[
                  { value: '', label: 'Nenhum' },
                  ...opcoes.lotes.map((l) => ({ value: l.id, label: l.nome })),
                ]}
              />
            </div>
          ) : (
            <div className="tauze-field-group" />
          )}
          <div className="tauze-field-group">
            <label className="tauze-label">Origem</label>
            <input
              className="tauze-input"
              value={origem}
              onChange={(e) => setOrigem(e.target.value)}
              placeholder="Ex.: Fazenda Boa Vista"
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Destino</label>
            <input
              className="tauze-input"
              value={destino}
              onChange={(e) => setDestino(e.target.value)}
              placeholder="Ex.: Frigorífico"
            />
          </div>
          {!prestacao && (
            <>
              <div className="tauze-field-group">
                <label className="tauze-label">Cabeças (opcional)</label>
                <CampoNumero
                  casas={0}
                  className="tauze-input"
                  min="1"
                  value={cabecas}
                  onChange={(e) => setCabecas(e.target.value)}
                />
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label">Peso da carga, kg (opcional)</label>
                <CampoNumero
                  className="tauze-input"
                  min="0"
                  value={peso}
                  onChange={(e) => setPeso(e.target.value)}
                />
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label">Número da GTA (opcional)</label>
                <input
                  className="tauze-input"
                  value={gta}
                  onChange={(e) => setGta(e.target.value)}
                />
              </div>
            </>
          )}
        </div>
      </section>

      <section className="tauze-form-section" style={{ ...sec, marginTop: '16px' }}>
        <div style={{ fontWeight: 800, fontSize: '13px', marginBottom: '8px' }}>
          Caminhão próprio {prestacao ? '' : '(opcional)'}
        </div>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Caminhão</label>
            <SearchableSelect
              value={maquinaId}
              onChange={(v: any) => setMaquinaId(v)}
              options={[
                ...(prestacao ? [] : [{ value: '', label: 'Não usei caminhão próprio' }]),
                ...opcoes.maquinas.map((m) => ({ value: m.id, label: m.nome })),
              ]}
              placeholder="Selecione o caminhão..."
            />
          </div>
          {maquinaId && (
            <>
              <div className="tauze-field-group">
                <label className="tauze-label">Uso ({emKm ? 'km' : 'h'})</label>
                <CampoNumero
                  className="tauze-input"
                  min="0"
                  value={uso}
                  onChange={(e) => setUso(e.target.value)}
                  placeholder={emKm ? 'Ex.: 180' : 'Ex.: 6'}
                />
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label">Motorista (opcional)</label>
                <SearchableSelect
                  value={operador}
                  onChange={(v: any) => setOperador(v)}
                  options={[
                    { value: '', label: 'Nenhum' },
                    ...operadoresAtivos.map((o) => ({ value: o.nome, label: o.nome })),
                  ]}
                  creatable={true}
                  placeholder="Selecione ou digite..."
                />
              </div>
              {emKm && operador && (
                <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
                  <label className="tauze-label" htmlFor="frete-horas-motorista">
                    Horas do motorista na viagem (opcional)
                  </label>
                  <CampoNumero
                    id="frete-horas-motorista"
                    casas={1}
                    min="0"
                    placeholder="Em branco, entra só o custo do caminhão"
                    value={horasMotorista}
                    onChange={(e) => setHorasMotorista(e.target.value)}
                  />
                </div>
              )}
              <div
                className="tauze-field-hint"
                style={{ gridColumn: '1 / -1', fontSize: '12px', color: 'hsl(var(--text-muted))' }}
              >
                O custo por {emKm ? 'km' : 'hora'} da máquina no dia fica gravado num apontamento de
                uso gerado por este frete.
              </div>
            </>
          )}
        </div>
      </section>

      {!freteNaCompra && (
        <section className="tauze-form-section" style={{ ...sec, marginTop: '16px' }}>
          <div style={{ fontWeight: 800, fontSize: '13px', marginBottom: '8px' }}>
            Transportadora de fora (opcional)
          </div>
          <div className="tauze-input-grid grid-col-2">
            <div className="tauze-field-group">
              <label className="tauze-label">Transportadora</label>
              <SearchableSelect
                value={transpId}
                onChange={(v: any) => setTranspId(v)}
                options={[
                  { value: '', label: 'Nenhuma' },
                  ...opcoes.transportadoras.map((t) => ({ value: t.id, label: t.nome })),
                ]}
                placeholder="Selecione..."
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Como ela cobra</label>
              <SearchableSelect
                value={base}
                onChange={(v: any) => setBase(v)}
                options={BASES_COBRANCA.filter(
                  (b) => b.value !== 'ARROBA' || vendePorArroba(especieId)
                )}
              />
            </div>
            {base === 'VIAGEM' ? (
              <div className="tauze-field-group">
                <label className="tauze-label">Valor do frete (R$)</label>
                <CampoMoeda
                  className="tauze-input"
                  min="0"
                  value={valorTerc}
                  onChange={(e) => setValorTerc(e.target.value)}
                />
              </div>
            ) : (
              <div className="tauze-field-group">
                <label className="tauze-label">
                  Valor por {base === 'KM' ? 'km' : base === 'CABECA' ? 'cabeça' : 'arroba'} (R$)
                </label>
                <CampoNumero
                  casas={4}
                  casasMinimas={2}
                  milharComPonto
                  className="tauze-input"
                  min="0"
                  value={unitario}
                  onChange={(e) => setUnitario(e.target.value)}
                />
              </div>
            )}
            {base === 'KM' && (
              <div className="tauze-field-group">
                <label className="tauze-label">Km rodados</label>
                <CampoNumero
                  className="tauze-input"
                  min="0"
                  value={km}
                  onChange={(e) => setKm(e.target.value)}
                />
              </div>
            )}
            <div className="tauze-field-group">
              <label className="tauze-label">Nº do CT-e ou recibo (opcional)</label>
              <input
                className="tauze-input"
                value={documento}
                onChange={(e) => setDocumento(e.target.value)}
              />
            </div>
            {base !== 'VIAGEM' && totalTerceiro > 0 && (
              <div style={{ gridColumn: '1 / -1', fontSize: '13px', fontWeight: 700 }}>
                Total do frete: {brl(totalTerceiro)}
                {base === 'ARROBA' ? ` (cerca de ${num(qtdBase)} @)` : ''}
              </div>
            )}
            {totalTerceiro > 0 && (
              <div style={{ gridColumn: '1 / -1' }}>
                {podeFinanceiro && (
                  <label
                    style={{
                      display: 'flex',
                      gap: '10px',
                      alignItems: 'center',
                      cursor: 'pointer',
                      fontSize: '13px',
                      fontWeight: 600,
                      marginBottom: '10px',
                    }}
                  >
                    <input
                      type="checkbox"
                      checked={comTitulo}
                      onChange={(e) => setComTitulo(e.target.checked)}
                      style={{
                        width: '18px',
                        height: '18px',
                        flexShrink: 0,
                        accentColor: 'hsl(var(--brand))',
                      }}
                    />
                    Lançar no Financeiro
                  </label>
                )}
                {comTitulo ? (
                  <ContaPagarCampos valor={contaPagar} onChange={setContaPagar} semFornecedor />
                ) : (
                  <div style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                    O valor entra só como custo: nada vai para o Contas a Pagar nem para o resultado
                    da fazenda.
                  </div>
                )}
              </div>
            )}
          </div>
        </section>
      )}

      {prestacao && (
        <section className="tauze-form-section" style={{ ...sec, marginTop: '16px' }}>
          <div style={{ fontWeight: 800, fontSize: '13px', marginBottom: '8px' }}>
            Cobrança do serviço
          </div>
          <div className="tauze-input-grid grid-col-2">
            <div className="tauze-field-group">
              <label className="tauze-label">Cliente</label>
              <SearchableSelect
                value={clienteId}
                onChange={(v: any) => setClienteId(v)}
                options={opcoes.clientes.map((c) => ({ value: c.id, label: c.nome }))}
                placeholder="Selecione o cliente..."
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Valor cobrado (R$)</label>
              <CampoMoeda
                className="tauze-input"
                min="0"
                value={valorCobr}
                onChange={(e) => setValorCobr(e.target.value)}
              />
            </div>
            <div className="tauze-field-group">
              <label className="tauze-label">Vencimento (gera conta a receber)</label>
              <input
                className="tauze-input"
                type="date"
                value={vencReceber}
                onChange={(e) => setVencReceber(e.target.value)}
              />
              <button
                type="button"
                className="glass-btn secondary"
                style={{ marginTop: '6px' }}
                onClick={() => setVencReceber(somaDias(data, 30))}
              >
                +30 dias
              </button>
            </div>
          </div>
        </section>
      )}

      <section className="tauze-form-section" style={{ ...sec, marginTop: '16px' }}>
        <div className="tauze-field-group">
          <label className="tauze-label">Observações</label>
          <textarea
            className="tauze-input tauze-textarea"
            rows={2}
            value={observacao}
            onChange={(e) => setObservacao(e.target.value)}
          />
        </div>
      </section>
    </SidePanel>
  );
};

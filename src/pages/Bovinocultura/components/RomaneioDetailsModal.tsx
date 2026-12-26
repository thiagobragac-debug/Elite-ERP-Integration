import { arrobasDeCarcaca, vendePorKgDeCarcaca } from '../../../constants/especies';
import { decimal } from '../../../utils/format';
import { quantos } from '../../../lib/concordar';
import React from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { AvisoCustoOrigem } from './AvisoCustoOrigem';
import {
  Clock,
  FileText,
  Truck,
  DollarSign,
  CheckCircle2,
  Activity,
  XCircle,
  Tag,
  MapPin,
} from 'lucide-react';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import {
  formatarDataBR,
  normalizarComposicao,
  quebraPesoPct,
  TIPO_DESTINO_LABEL,
} from '../../../utils/romaneio';
import { nomeDaBase, type BaseAcerto } from '../../../utils/acertoRomaneio';

interface RomaneioDetailsModalProps {
  isOpen: boolean;
  onClose: () => void;
  romaneio: any;
  onDownloadPDF: (row: any) => void;
}

const moeda = (v: unknown) =>
  new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' }).format(Number(v) || 0);

const getStatusIcon = (status: string) => {
  switch (status) {
    case 'Concluído':
      return <CheckCircle2 size={16} color="hsl(142 71% 45%)" />;
    case 'Em Trânsito':
      return <Truck size={16} color="hsl(217 91% 60%)" />;
    case 'Pendente':
      return <Activity size={16} color="hsl(38 92% 50%)" />;
    case 'Cancelado':
      return <XCircle size={16} color="hsl(348 83% 47%)" />;
    default:
      return null;
  }
};

const getStatusStyle = (status: string) => {
  switch (status) {
    case 'Concluído':
      return { bg: 'hsl(142 71% 45% / 0.1)', text: 'hsl(142 71% 45%)' };
    case 'Em Trânsito':
      return { bg: 'hsl(217 91% 60% / 0.1)', text: 'hsl(217 91% 60%)' };
    case 'Pendente':
      return { bg: 'hsl(38 92% 50% / 0.1)', text: 'hsl(38 92% 50%)' };
    case 'Cancelado':
      return { bg: 'hsl(348 83% 47% / 0.1)', text: 'hsl(348 83% 47%)' };
    default:
      return { bg: 'hsl(var(--text-muted) / 0.1)', text: 'hsl(var(--text-muted))' };
  }
};

export const RomaneioDetailsModal: React.FC<RomaneioDetailsModalProps> = ({
  isOpen,
  onClose,
  romaneio,
  onDownloadPDF,
}) => {
  const arrobasCarcacaReal = arrobasDeCarcaca(
    Number(romaneio?.peso_carcaca_kg) || 0,
    romaneio?.especie_id
  );
  // Linha do tempo (gravada pelo trigger do banco a cada mudança de status).
  const { data: historico = [] } = useQuery({
    queryKey: ['romaneio_historico', romaneio?.id],
    enabled: isOpen && !!romaneio?.id,
    staleTime: 30 * 1000,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('romaneio_historico')
        .select('id, status_anterior, status_novo, observacao, created_at, usuario_id')
        .eq('romaneio_id', romaneio.id)
        .order('created_at', { ascending: true });
      if (error) {
        throw error;
      }
      const ids = [...new Set((data || []).map((h) => h.usuario_id).filter(Boolean))] as string[];
      const nomes: Record<string, string> = {};
      if (ids.length > 0) {
        const { data: perfis } = await supabase
          .from('profiles')
          .select('id, full_name')
          .in('id', ids);
        (perfis || []).forEach((p: any) => {
          if (p.full_name) {
            nomes[p.id] = p.full_name;
          }
        });
      }
      return (data || []).map((h) => ({
        ...h,
        usuario: h.usuario_id ? nomes[h.usuario_id] : null,
      }));
    },
  });

  if (!isOpen || !romaneio) {
    return null;
  }

  const colors = getStatusStyle(romaneio.status);

  const columns = [
    {
      header: 'Categoria',
      accessor: (item: any) => (
        <span style={{ fontWeight: 700 }}>
          {item.categoria}{' '}
          <span style={{ color: 'hsl(var(--text-muted))', fontWeight: 600 }}>({item.raca})</span>
        </span>
      ),
      align: 'left' as const,
    },
    {
      header: 'Qtd',
      accessor: (item: any) => <span style={{ fontWeight: 700 }}>{item.qtd} cbç</span>,
      align: 'center' as const,
    },
    {
      header: 'Peso Médio',
      accessor: (item: any) => (
        <span style={{ fontWeight: 700 }}>{decimal(item.peso_medio, 1)} kg</span>
      ),
      align: 'right' as const,
    },
  ];

  const composicao = normalizarComposicao(romaneio.composicao_carga);
  const tableData =
    composicao.length > 0
      ? composicao
      : [
          {
            id: 'misto',
            categoria: 'Misto / Não Especificado',
            raca: '---',
            qtd: romaneio.animais_qtd,
            peso_medio: 0,
          },
        ];
  const documentos =
    [
      romaneio.gta_numero
        ? `GTA ${romaneio.gta_numero}${romaneio.gta_serie ? `/${romaneio.gta_serie}` : ''}`
        : '',
      romaneio.nfe ? `NF-e ${romaneio.nfe}` : '',
    ]
      .filter(Boolean)
      .join(' · ') || '—';

  const footer = (
    <div style={{ display: 'flex', gap: '12px', justifyContent: 'flex-end', width: '100%' }}>
      <button
        type="button"
        className="glass-btn secondary"
        onClick={onClose}
        style={{ textTransform: 'none', fontWeight: 700 }}
      >
        Fechar
      </button>
      <button
        type="button"
        className="primary-btn"
        onClick={() => onDownloadPDF(romaneio)}
        style={{
          textTransform: 'none',
          fontWeight: 700,
          padding: '10px 20px',
          borderRadius: '12px',
        }}
      >
        <FileText size={16} />
        Baixar PDF
      </button>
    </div>
  );

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      title={`Romaneio ${romaneio.codigo || romaneio.id}`}
      subtitle={`Embarque em ${formatarDataBR(romaneio.data)}${
        romaneio.data_chegada ? ` · Chegada em ${formatarDataBR(romaneio.data_chegada)}` : ''
      }`}
      icon={Truck}
      size="medium"
      customFooter={footer}
    >
      <div style={{ gridColumn: 'span 4', display: 'flex', flexDirection: 'column', gap: '20px' }}>
        {/* Status Badge */}
        <div style={{ display: 'flex', justifyContent: 'flex-end', marginBottom: '8px' }}>
          <span
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              padding: '6px 12px',
              borderRadius: '12px',
              background: colors.bg,
              color: colors.text,
              fontSize: '12px',
              fontWeight: 800,
              gap: '6px',
            }}
          >
            {getStatusIcon(romaneio.status)}
            {romaneio.status}
          </span>
        </div>

        {romaneio.status === 'Cancelado' && romaneio.motivo_cancelamento && (
          <div
            style={{
              background: 'hsl(348 83% 47% / 0.08)',
              border: '1px solid hsl(348 83% 47% / 0.3)',
              borderRadius: '14px',
              padding: '10px 14px',
              fontSize: '13px',
              color: 'hsl(var(--text-main))',
            }}
          >
            <strong>Motivo do cancelamento:</strong> {romaneio.motivo_cancelamento}
          </div>
        )}

        {/* Informações Gerais */}
        <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '16px' }}>
          <div
            style={{
              background: 'hsl(var(--bg-main)/0.4)',
              padding: '12px 16px',
              borderRadius: '14px',
              border: '1px solid hsl(var(--border))',
            }}
          >
            <label
              style={{
                fontSize: '11px',
                fontWeight: 800,
                color: 'hsl(var(--text-muted))',
                display: 'block',
                marginBottom: '4px',
              }}
            >
              Comprador
            </label>
            <span style={{ fontWeight: 700, color: 'hsl(var(--text-main))', fontSize: '14px' }}>
              {romaneio.comprador}
            </span>
          </div>
          <div
            style={{
              background: 'hsl(var(--bg-main)/0.4)',
              padding: '12px 16px',
              borderRadius: '14px',
              border: '1px solid hsl(var(--border))',
            }}
          >
            <label
              style={{
                fontSize: '11px',
                fontWeight: 800,
                color: 'hsl(var(--text-muted))',
                display: 'block',
                marginBottom: '4px',
              }}
            >
              Destino
              {romaneio.tipo_destino
                ? ` · ${TIPO_DESTINO_LABEL[romaneio.tipo_destino] || romaneio.tipo_destino}`
                : ''}
            </label>
            <span
              style={{
                fontWeight: 700,
                color: 'hsl(var(--text-main))',
                fontSize: '14px',
                display: 'flex',
                alignItems: 'center',
                gap: '4px',
              }}
            >
              <MapPin size={14} style={{ color: 'hsl(var(--text-muted))' }} />
              {romaneio.destino}
            </span>
          </div>
        </div>

        {/* Dados de Transporte */}
        <div
          style={{
            background: 'hsl(var(--bg-main)/0.4)',
            padding: '16px',
            borderRadius: '16px',
            border: '1px solid hsl(var(--border))',
            display: 'flex',
            flexDirection: 'column',
            gap: '12px',
          }}
        >
          <h4
            style={{
              margin: 0,
              fontSize: '11px',
              fontWeight: 900,
              color: 'hsl(var(--text-muted))',
              borderBottom: '1px solid hsl(var(--border))',
              paddingBottom: '6px',
            }}
          >
            Dados Logísticos
          </h4>
          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr 1fr', gap: '12px' }}>
            <div>
              <label
                style={{
                  fontSize: '10px',
                  fontWeight: 700,
                  color: 'hsl(var(--text-muted))',
                  display: 'block',
                  marginBottom: '2px',
                }}
              >
                Motorista
              </label>
              <span style={{ fontSize: '13px', fontWeight: 700, color: 'hsl(var(--text-main))' }}>
                {romaneio.motorista}
              </span>
            </div>
            <div>
              <label
                style={{
                  fontSize: '10px',
                  fontWeight: 700,
                  color: 'hsl(var(--text-muted))',
                  display: 'block',
                  marginBottom: '2px',
                }}
              >
                Veículo (Placa)
              </label>
              <span
                style={{
                  fontSize: '13px',
                  fontWeight: 700,
                  color: 'hsl(var(--text-main))',
                  fontFamily: 'monospace',
                }}
              >
                {romaneio.placa}
              </span>
            </div>
            <div>
              <label
                style={{
                  fontSize: '10px',
                  fontWeight: 700,
                  color: 'hsl(var(--text-muted))',
                  display: 'block',
                  marginBottom: '2px',
                }}
              >
                GTA / NF-e
              </label>
              <span
                style={{
                  fontSize: '13px',
                  fontWeight: 700,
                  color: 'hsl(var(--text-main))',
                  fontFamily: 'monospace',
                }}
              >
                {documentos}
              </span>
            </div>
          </div>
        </div>

        {/* Chegada (só em romaneio concluído) */}
        {romaneio.status === 'Concluído' && (
          <div
            style={{
              background: 'hsl(142 71% 45% / 0.06)',
              border: '1px solid hsl(142 71% 45% / 0.25)',
              borderRadius: '16px',
              padding: '14px 16px',
              display: 'flex',
              flexDirection: 'column',
              gap: '6px',
              fontSize: '13px',
              color: 'hsl(var(--text-main))',
            }}
          >
            <h4
              style={{
                margin: 0,
                fontSize: '11px',
                fontWeight: 900,
                color: 'hsl(var(--text-muted))',
              }}
            >
              Chegada
            </h4>
            <span>
              <strong>Data:</strong>{' '}
              {romaneio.data_chegada ? formatarDataBR(romaneio.data_chegada) : '—'}
            </span>
            {romaneio.peso_chegada_kg ? (
              <span>
                <strong>Peso na chegada:</strong>{' '}
                {Number(romaneio.peso_chegada_kg).toLocaleString('pt-BR', {
                  maximumFractionDigits: 1,
                })}{' '}
                kg
                {(() => {
                  const embarcado = composicao.reduce((s, i) => s + i.peso_total, 0);
                  const q = quebraPesoPct(embarcado, Number(romaneio.peso_chegada_kg));
                  return q === null
                    ? ''
                    : ` · ${q >= 0 ? 'quebra' : 'ganho'} de ${Math.abs(q).toFixed(1).replace('.', ',')}%`;
                })()}
              </span>
            ) : null}
            <span>
              <strong>Mortos no transporte:</strong> {Number(romaneio.mortos_qtd || 0)}
            </span>
            {romaneio.observacao_chegada && (
              <span>
                <strong>Obs.:</strong> {romaneio.observacao_chegada}
              </span>
            )}
          </div>
        )}

        {/* Acerto da venda/abate (o que o comprador de fato pagou) */}
        {romaneio.status === 'Concluído' && romaneio.tipo_destino !== 'TRANSFERENCIA' && (
          <div
            style={{
              background: 'hsl(var(--bg-main)/0.4)',
              border: '1px solid hsl(var(--border))',
              borderRadius: '16px',
              padding: '14px 16px',
              display: 'flex',
              flexDirection: 'column',
              gap: '6px',
              fontSize: '13px',
              color: 'hsl(var(--text-main))',
            }}
          >
            <h4
              style={{
                margin: 0,
                fontSize: '11px',
                fontWeight: 900,
                color: 'hsl(var(--text-muted))',
              }}
            >
              Acerto
            </h4>
            {!romaneio.acerto_data ? (
              <span style={{ color: 'hsl(38 92% 40%)' }}>
                Acerto ainda não lançado: a conta a receber está pelo valor estimado no embarque.
              </span>
            ) : (
              <>
                <span>
                  <strong>Data:</strong> {formatarDataBR(romaneio.acerto_data)}
                  {romaneio.acerto_vencimento
                    ? ` · vencimento ${formatarDataBR(romaneio.acerto_vencimento)}`
                    : ''}
                </span>
                <span>
                  <strong>Apuração:</strong>{' '}
                  {romaneio.acerto_base
                    ? nomeDaBase(romaneio.acerto_base as BaseAcerto, romaneio.especie_id)
                    : '—'}
                  {Number(romaneio.preco_acerto) > 0
                    ? ` · ${moeda(romaneio.preco_acerto)}${
                        {
                          CARCACA: vendePorKgDeCarcaca(romaneio.especie_id)
                            ? '/kg de carcaça'
                            : '/@',
                          PESO_VIVO: '/kg',
                          CABECA: '/cab.',
                          VALOR: '',
                          CATEGORIA: '/@ (média)',
                          ANIMAL: '/@ (média)',
                        }[romaneio.acerto_base as BaseAcerto] ?? ''
                      }`
                    : ''}
                </span>
                {romaneio.divergencia_cabecas ? (
                  <span style={{ color: 'hsl(38 92% 40%)' }}>
                    <strong>Divergência de cabeças:</strong>{' '}
                    {romaneio.divergencia_cabecas > 0 ? '+' : ''}
                    {romaneio.divergencia_cabecas} ({romaneio.divergencia_motivo})
                  </span>
                ) : null}
                {romaneio.peso_carcaca_kg ? (
                  <span>
                    <strong>Carcaça:</strong>{' '}
                    {Number(romaneio.peso_carcaca_kg).toLocaleString('pt-BR', {
                      maximumFractionDigits: 1,
                    })}{' '}
                    kg
                    {arrobasCarcacaReal !== null &&
                      ` (${arrobasCarcacaReal.toLocaleString('pt-BR', { maximumFractionDigits: 2 })} @)`}
                    {romaneio.rendimento_real_pct
                      ? ` · rendimento real ${Number(romaneio.rendimento_real_pct).toLocaleString('pt-BR', { maximumFractionDigits: 2 })}%`
                      : ''}
                  </span>
                ) : null}
                {romaneio.peso_vivo_acerto_kg ? (
                  <span>
                    <strong>Peso vivo pago:</strong>{' '}
                    {Number(romaneio.peso_vivo_acerto_kg).toLocaleString('pt-BR', {
                      maximumFractionDigits: 1,
                    })}{' '}
                    kg
                  </span>
                ) : null}
                <span>
                  <strong>Bruto:</strong> {moeda(romaneio.valor_bruto)}
                  {Number(romaneio.valor_bonificacoes) > 0
                    ? ` · bonificações ${moeda(romaneio.valor_bonificacoes)}`
                    : ''}
                  {Number(romaneio.valor_descontos) > 0
                    ? ` · descontos ${moeda(romaneio.valor_descontos)}`
                    : ''}
                  {Number(romaneio.valor_funrural) > 0
                    ? ` · Funrural/Senar ${moeda(romaneio.valor_funrural)}`
                    : ''}
                </span>
                <span>
                  <strong>Líquido a receber:</strong>{' '}
                  <strong style={{ color: 'hsl(142 71% 40%)' }}>
                    {moeda(romaneio.valor_liquido)}
                  </strong>
                </span>
                {romaneio.acerto_observacao && (
                  <span>
                    <strong>Obs.:</strong> {romaneio.acerto_observacao}
                  </span>
                )}
              </>
            )}
          </div>
        )}

        {/* Valores e Cargas */}
        <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '16px' }}>
          <div
            style={{
              background: 'hsl(var(--bg-main)/0.4)',
              padding: '16px',
              borderRadius: '16px',
              border: '1px solid hsl(var(--border))',
              display: 'flex',
              alignItems: 'center',
              gap: '12px',
            }}
          >
            <div
              style={{
                padding: '10px',
                background: 'hsl(var(--brand)/0.1)',
                color: 'hsl(var(--brand))',
                borderRadius: '12px',
              }}
            >
              <Tag size={18} />
            </div>
            <div>
              <label
                style={{
                  fontSize: '10px',
                  fontWeight: 800,
                  color: 'hsl(var(--text-muted))',
                  display: 'block',
                }}
              >
                Volume Total
              </label>
              <span style={{ fontSize: '16px', fontWeight: 900, color: 'hsl(var(--text-main))' }}>
                {quantos(romaneio.animais_qtd, 'cabeça', 'cabeças')}
              </span>
            </div>
          </div>

          <div
            style={{
              background: 'hsl(var(--bg-main)/0.4)',
              padding: '16px',
              borderRadius: '16px',
              border: '1px solid hsl(var(--border))',
              display: 'flex',
              alignItems: 'center',
              gap: '12px',
            }}
          >
            <div
              style={{
                padding: '10px',
                background: 'hsl(142 71% 45%/0.1)',
                color: 'hsl(142 71% 45%)',
                borderRadius: '12px',
              }}
            >
              <DollarSign size={18} />
            </div>
            <div>
              <label
                style={{
                  fontSize: '10px',
                  fontWeight: 800,
                  color: 'hsl(var(--text-muted))',
                  display: 'block',
                }}
              >
                {romaneio.acerto_data ? 'Faturamento (acerto)' : 'Faturamento Est.'}
              </label>
              <span style={{ fontSize: '16px', fontWeight: 900, color: 'hsl(142 71% 45%)' }}>
                {moeda(romaneio.acerto_data ? romaneio.valor_liquido : romaneio.valor_estimado)}
              </span>
            </div>
          </div>
        </div>

        {romaneio.tipo_destino !== 'TRANSFERENCIA' && <AvisoCustoOrigem romaneioId={romaneio.id} />}

        {/* Animais Carregados */}
        <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
          <h4
            style={{
              margin: 0,
              fontSize: '11px',
              fontWeight: 900,
              color: 'hsl(var(--text-muted))',
            }}
          >
            Composição da Carga (Lote)
          </h4>
          <div
            style={{
              border: '1px solid hsl(var(--border))',
              borderRadius: '14px',
              overflow: 'hidden',
            }}
          >
            <ModernTable
              columns={columns}
              data={tableData}
              loading={false}
              hideHeader={true}
              emptyState={
                <EmptyState
                  icon={Tag}
                  title="Sem Composição"
                  description="Nenhuma composição de carga detalhada encontrada."
                />
              }
            />
          </div>
        </div>

        {/* Linha do tempo */}
        {historico.length > 0 && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
            <h4
              style={{
                margin: 0,
                fontSize: '11px',
                fontWeight: 900,
                color: 'hsl(var(--text-muted))',
              }}
            >
              Histórico
            </h4>
            <ol
              style={{
                listStyle: 'none',
                margin: 0,
                padding: 0,
                display: 'flex',
                flexDirection: 'column',
                gap: '8px',
              }}
            >
              {historico.map((h) => (
                <li
                  key={h.id}
                  style={{
                    display: 'flex',
                    gap: '10px',
                    alignItems: 'flex-start',
                    padding: '8px 12px',
                    border: '1px solid hsl(var(--border))',
                    borderRadius: '12px',
                    background: 'hsl(var(--bg-main)/0.4)',
                  }}
                >
                  <Clock
                    size={14}
                    style={{ marginTop: '2px', color: 'hsl(var(--text-muted))', flexShrink: 0 }}
                  />
                  <div style={{ display: 'flex', flexDirection: 'column', gap: '2px' }}>
                    <span
                      style={{ fontSize: '13px', fontWeight: 700, color: 'hsl(var(--text-main))' }}
                    >
                      {h.status_anterior
                        ? `${h.status_anterior} → ${h.status_novo}`
                        : h.status_novo}
                    </span>
                    {h.observacao && (
                      <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                        {h.observacao}
                      </span>
                    )}
                    <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
                      {new Date(h.created_at).toLocaleString('pt-BR')}
                      {h.usuario ? ` · ${h.usuario}` : ''}
                    </span>
                  </div>
                </li>
              ))}
            </ol>
          </div>
        )}
      </div>
    </SidePanel>
  );
};

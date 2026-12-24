import { quantia } from '../../../utils/format';
import { quantos } from '../../../lib/concordar';
import React, { useEffect, useState } from 'react';
import { BarChart2, ShoppingCart } from 'lucide-react';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { brl, motivoNaoAprovar } from '../utils/cotacao';

interface Props {
  isOpen: boolean;
  onClose: () => void;
  /** linha de grupo gerada por `agruparCotacoes` */
  grupo: any;
  podeAprovar?: boolean;
  /** contrata uma proposta (índice no mapa) por item; só dos mapas ainda em análise */
  onContratar: (escolhas: { mapaId: string; indice: number }[]) => Promise<void>;
  /** abre o pedido com o fornecedor contratado (traz todos os itens dele no grupo) */
  onGerarPedido: (mapaId: string) => void;
}

/**
 * COM-03: matriz do grupo — itens nas linhas, fornecedores nas colunas. Contrata por item (vencedores
 * diferentes) ou o grupo inteiro com um fornecedor; depois gera um pedido por fornecedor vencedor.
 */
export const QuotationGroupModal: React.FC<Props> = ({
  isOpen,
  onClose,
  grupo,
  podeAprovar = true,
  onContratar,
  onGerarPedido,
}) => {
  const [escolha, setEscolha] = useState<Record<string, number>>({});
  const [salvando, setSalvando] = useState(false);

  useEffect(() => {
    if (isOpen) {
      queueMicrotask(() => setEscolha({}));
    }
  }, [isOpen, grupo?.id]);

  if (!isOpen || !grupo) {
    return null;
  }
  const { mapas }: { mapas: any[] } = grupo;
  const abertos = mapas.filter((m) => m.status !== 'closed');
  const fornecedores = grupo.resumo.propostas as any[];

  const propostaDe = (m: any, supplierId: string) =>
    (m.resumo.propostas as any[]).find((p) => p.supplier_id === supplierId);

  const contratarGrupoCom = (supplierId: string) => {
    const nova: Record<string, number> = {};
    abertos.forEach((m) => {
      const p = propostaDe(m, supplierId);
      if (p) {
        nova[m.id] = p.indice;
      }
    });
    setEscolha(nova);
  };

  const confirmar = async () => {
    const escolhas = abertos
      .filter((m) => escolha[m.id] !== undefined)
      .map((m) => ({ mapaId: m.id, indice: escolha[m.id] }));
    setSalvando(true);
    try {
      await onContratar(escolhas);
    } finally {
      setSalvando(false);
    }
  };

  // um botão de pedido por fornecedor vencedor que ainda não tem pedido
  const vencedores = new Map<string, { nome: string; mapas: any[] }>();
  mapas
    .filter((m) => m.status === 'closed' && m.resumo.vencedor)
    .forEach((m) => {
      const v = m.resumo.vencedor;
      const atual = vencedores.get(v.supplier_id) || { nome: v.nome, mapas: [] as any[] };
      atual.mapas.push(m);
      vencedores.set(v.supplier_id, atual);
    });

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={(e) => {
        e.preventDefault();
        onClose();
      }}
      title="Cotação de vários itens"
      subtitle={`${quantos(mapas.length, 'item', 'itens')} da mesma solicitação`}
      icon={BarChart2}
      hideSubmit={true}
      size="xlarge"
    >
      <div style={{ overflowX: 'auto' }}>
        <table className="tauze-table" style={{ width: '100%', fontSize: 12 }}>
          <thead>
            <tr>
              <th style={{ textAlign: 'left' }}>Item</th>
              {fornecedores.map((f) => (
                <th key={f.supplier_id}>{f.nome}</th>
              ))}
            </tr>
          </thead>
          <tbody>
            {mapas.map((m) => (
              <tr key={m.id}>
                <td style={{ textAlign: 'left' }}>
                  <strong>{m.titulo}</strong>
                  <div style={{ color: '#64748b' }}>
                    {quantia(m.quantidade)} {m.unidade}
                  </div>
                </td>
                {fornecedores.map((f) => {
                  const p = propostaDe(m, f.supplier_id);
                  if (!p) {
                    return <td key={f.supplier_id}>—</td>;
                  }
                  const fechado = m.status === 'closed';
                  const motivo = motivoNaoAprovar(p);
                  return (
                    <td key={f.supplier_id} style={{ textAlign: 'center' }}>
                      {fechado ? (
                        <span
                          style={{
                            fontWeight: p.vencedor ? 800 : 400,
                            color: p.vencedor ? '#059669' : undefined,
                          }}
                        >
                          {brl(p.preco)} {p.vencedor ? '✔' : ''}
                        </span>
                      ) : (
                        <label
                          title={motivo || undefined}
                          style={{ display: 'inline-flex', gap: 4 }}
                        >
                          <input
                            type="radio"
                            name={`item-${m.id}`}
                            disabled={!podeAprovar || !!motivo}
                            checked={escolha[m.id] === p.indice}
                            onChange={() => setEscolha({ ...escolha, [m.id]: p.indice })}
                          />
                          {brl(p.preco)}
                        </label>
                      )}
                    </td>
                  );
                })}
              </tr>
            ))}
            <tr>
              <td style={{ textAlign: 'left', fontWeight: 800 }}>
                Custo total do grupo (com frete)
              </td>
              {fornecedores.map((f) => (
                <td key={f.supplier_id} style={{ textAlign: 'center', fontWeight: 800 }}>
                  {f.valida ? brl(f.custoTotal) : 'incompleta'}
                </td>
              ))}
            </tr>
            {abertos.length > 0 && (
              <tr>
                <td />
                {fornecedores.map((f) => (
                  <td key={f.supplier_id} style={{ textAlign: 'center' }}>
                    <button
                      type="button"
                      className="glass-btn"
                      disabled={!podeAprovar || !f.valida}
                      onClick={() => contratarGrupoCom(f.supplier_id)}
                    >
                      Grupo inteiro
                    </button>
                  </td>
                ))}
              </tr>
            )}
          </tbody>
        </table>
      </div>

      {abertos.length > 0 && (
        <div style={{ marginTop: 16, display: 'flex', gap: 8, alignItems: 'center' }}>
          <button
            type="button"
            className="glass-btn primary"
            disabled={!podeAprovar || salvando || abertos.some((m) => escolha[m.id] === undefined)}
            onClick={confirmar}
          >
            Contratar escolhas
          </button>
          <span style={{ fontSize: 11, color: '#64748b' }}>
            Escolha um fornecedor para cada item em análise. Cada item contratado encerra o seu
            mapa.
          </span>
        </div>
      )}

      {vencedores.size > 0 && (
        <div style={{ marginTop: 16, display: 'flex', flexDirection: 'column', gap: 8 }}>
          <strong style={{ fontSize: 12 }}>Gerar pedidos do grupo (um por fornecedor)</strong>
          {[...vencedores.entries()].map(([id, v]) => {
            const comPedido = v.mapas.some((m) => m.pedido);
            return (
              <button
                key={id}
                type="button"
                className="glass-btn"
                disabled={comPedido}
                onClick={() => onGerarPedido(v.mapas[0].id)}
              >
                <ShoppingCart size={14} /> {v.nome} — {v.mapas.length}{' '}
                {v.mapas.length === 1 ? 'item' : 'itens'}
                {comPedido ? ' (pedido já gerado)' : ''}
              </button>
            );
          })}
        </div>
      )}
    </SidePanel>
  );
};

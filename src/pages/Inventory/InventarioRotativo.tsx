import { concordar } from '../../lib/concordar';
import React, { useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { hojeBrasilia, formatDateBR } from '../../utils/date';
import { situacaoRotativa, type ContagemFeita } from './inventarioRotativoRegras';

interface Deposito {
  id: string;
  nome: string;
  inventario_a_cada_dias: number | null;
}

interface Props {
  fazendaId: string;
  contagens: ContagemFeita[];
  podeEditar: boolean;
  onIniciar: (depositoId: string) => void;
}

/** Contagem rotativa: intervalo por depósito e aviso do que está vencido. */
export const InventarioRotativo: React.FC<Props> = ({
  fazendaId,
  contagens,
  podeEditar,
  onIniciar,
}) => {
  const qc = useQueryClient();
  const [aberto, setAberto] = useState(false);
  const { data: depositos } = useQuery({
    queryKey: ['inventario_rotativo', fazendaId],
    // sem a coluna no banco (migration não aplicada) o quadro simplesmente não aparece
    retry: false,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('depositos')
        .select('id, nome, inventario_a_cada_dias' as any)
        .eq('fazenda_id', fazendaId)
        .is('deleted_at', null)
        .order('nome');
      if (error) {
        throw error;
      }
      return (data ?? []) as unknown as Deposito[];
    },
  });

  if (!depositos?.length) {
    return null;
  }
  const hoje = hojeBrasilia();
  const situacoes = depositos.map((d) => ({
    ...d,
    ...situacaoRotativa(d.id, d.inventario_a_cada_dias, contagens, hoje),
  }));
  const vencidos = situacoes.filter((d) => d.vencido);
  const programados = situacoes.filter((d) => d.inventario_a_cada_dias).length;

  const salvar = async (d: Deposito, texto: string) => {
    const dias = texto.trim() ? Math.round(Number(texto)) : null;
    if (dias === d.inventario_a_cada_dias) {
      return;
    }
    if (dias !== null && !(dias >= 1 && dias <= 730)) {
      toast.error('Informe de 1 a 730 dias, ou deixe em branco.');
      return;
    }
    const { error } = await supabase
      .from('depositos')
      .update({ inventario_a_cada_dias: dias } as any)
      .eq('id', d.id);
    if (error) {
      toast.error('Não foi possível salvar o intervalo de contagem.');
      return;
    }
    qc.invalidateQueries({ queryKey: ['inventario_rotativo'] });
  };

  return (
    <section
      aria-label="Contagem rotativa"
      style={{
        border: '1px solid hsl(var(--border))',
        borderRadius: 12,
        padding: '10px 16px',
        marginBottom: 12,
        fontSize: 13,
      }}
    >
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
        <strong>
          Contagem rotativa:{' '}
          {programados === 0
            ? 'nenhum depósito programado'
            : vencidos.length === 0
              ? 'em dia'
              : concordar(`${vencidos.length} depósito(s) para contar`)}
        </strong>
        {podeEditar && (
          <button type="button" className="glass-btn secondary" onClick={() => setAberto(!aberto)}>
            {aberto ? 'Fechar' : 'Programar'}
          </button>
        )}
      </div>
      {(aberto ? situacoes : vencidos).map((d) => (
        <div
          key={d.id}
          style={{ display: 'flex', flexWrap: 'wrap', alignItems: 'center', gap: 12, marginTop: 8 }}
        >
          <span style={{ minWidth: 180 }}>{d.nome}</span>
          <span style={{ color: d.vencido ? '#b45309' : 'hsl(var(--text-muted))' }}>
            {d.ultima ? `última contagem em ${formatDateBR(d.ultima)}` : 'nunca contado'}
          </span>
          {aberto && (
            <label style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
              contar a cada
              <input
                key={d.inventario_a_cada_dias ?? ''}
                type="number"
                min={1}
                max={730}
                className="tauze-input"
                style={{ width: 80 }}
                defaultValue={d.inventario_a_cada_dias ?? ''}
                onBlur={(e) => salvar(d, e.target.value)}
              />
              dias
            </label>
          )}
          {d.vencido && podeEditar && (
            <button type="button" className="glass-btn secondary" onClick={() => onIniciar(d.id)}>
              Iniciar contagem
            </button>
          )}
        </div>
      ))}
    </section>
  );
};

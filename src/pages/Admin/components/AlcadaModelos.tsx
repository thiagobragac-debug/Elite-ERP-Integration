import React, { useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { ShieldAlert } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';

const MODULO = 'Pedidos de Compra';

type Modelo = 'PEQUENA' | 'MEDIA';

/** Faixas de cada modelo (EST-14). Abaixo da primeira faixa o pedido sai sem aprovação. */
export const MODELOS_ALCADA: Record<
  Modelo,
  {
    titulo: string;
    descricao: string;
    faixas: { min: number; max: number | null; aprovador: 'dono' | 'gerente'; label: string }[];
  }
> = {
  PEQUENA: {
    titulo: 'Fazenda pequena',
    descricao: 'Pedidos a partir de R$ 5.000 precisam do dono.',
    faixas: [{ min: 5000, max: null, aprovador: 'dono', label: 'Compras a partir de R$ 5.000' }],
  },
  MEDIA: {
    titulo: 'Fazenda média',
    descricao: 'De R$ 5.000 a R$ 20.000 o gerente aprova; acima de R$ 20.000, o dono.',
    faixas: [
      { min: 5000, max: 20000, aprovador: 'gerente', label: 'Compras de R$ 5.000 a R$ 20.000' },
      { min: 20000, max: null, aprovador: 'dono', label: 'Compras acima de R$ 20.000' },
    ],
  },
};

/**
 * Modelos de alçada para pedidos de compra: sem nenhuma regra ativa o pedido sai direto, sem aprovação.
 * Mostra o aviso permanente e deixa aplicar um modelo escolhendo quem é o dono e o gerente.
 */
export const AlcadaModelos: React.FC<{ regras: { module: string; active?: boolean }[] }> = ({
  regras,
}) => {
  const { activeTenantId } = useTenant();
  const queryClient = useQueryClient();
  const [aberto, setAberto] = useState(false);
  const [modelo, setModelo] = useState<Modelo>('PEQUENA');
  const [dono, setDono] = useState('');
  const [gerente, setGerente] = useState('');
  const [salvando, setSalvando] = useState(false);

  const semControle = !regras.some((r) => r.module === MODULO && r.active !== false);

  const { data: usuarios = [] } = useQuery({
    queryKey: ['alcada_modelos_usuarios', activeTenantId],
    enabled: !!activeTenantId && aberto,
    queryFn: async () => {
      const { data, error } = await supabase
        .from('profiles_view')
        .select('id, name, email')
        .eq('tenant_id', activeTenantId);
      if (error) {
        throw error;
      }
      return (data || []) as { id: string; name: string | null; email: string | null }[];
    },
  });

  if (!semControle) {
    return null;
  }

  const precisaGerente = modelo === 'MEDIA';
  const aplicar = async () => {
    if (!dono || (precisaGerente && !gerente)) {
      toast.error('Escolha quem aprova em cada faixa.');
      return;
    }
    if (precisaGerente && dono === gerente) {
      toast.error('O dono e o gerente devem ser pessoas diferentes.');
      return;
    }
    setSalvando(true);
    const linhas = MODELOS_ALCADA[modelo].faixas.map((f) => ({
      tenant_id: activeTenantId,
      module: MODULO,
      condition_label: f.label,
      min_amount: f.min,
      max_amount: f.max,
      approvers: [
        {
          level: 1,
          profile: `user_${f.aprovador === 'dono' ? dono : gerente}`,
          slaHours: 48,
        },
      ],
      stages: 1,
      active: true,
      permite_autoaprovacao: false,
    }));
    const { error } = await supabase.from('approval_rules').insert(linhas);
    setSalvando(false);
    if (error) {
      toast.error(error.message);
      return;
    }
    toast.success('Modelo de alçada aplicado aos pedidos de compra.');
    setAberto(false);
    queryClient.invalidateQueries({ queryKey: ['approvals'] });
  };

  const nome = (u: { name: string | null; email: string | null }) =>
    u.name || u.email || '(sem nome)';

  return (
    <div
      role="status"
      style={{
        margin: '0 0 16px',
        padding: '12px 16px',
        borderRadius: 12,
        background: 'rgba(245, 158, 11, 0.12)',
        border: '1px solid rgba(245, 158, 11, 0.4)',
        display: 'flex',
        flexDirection: 'column',
        gap: 10,
        fontSize: 13,
      }}
    >
      <div style={{ display: 'flex', gap: 10, alignItems: 'center', flexWrap: 'wrap' }}>
        <ShieldAlert size={18} />
        <span style={{ flex: 1 }}>
          <strong>Pedidos de compra sem controle de alçada.</strong> Hoje qualquer pedido é liberado
          sem aprovação, seja qual for o valor.
        </span>
        <button type="button" className="glass-btn secondary" onClick={() => setAberto((v) => !v)}>
          {aberto ? 'Fechar' : 'Aplicar um modelo'}
        </button>
      </div>
      {aberto && (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
          <div style={{ display: 'flex', gap: 12, flexWrap: 'wrap' }}>
            {(Object.keys(MODELOS_ALCADA) as Modelo[]).map((m) => (
              <label key={m} style={{ display: 'flex', gap: 8, alignItems: 'flex-start' }}>
                <input
                  type="radio"
                  name="modelo-alcada"
                  checked={modelo === m}
                  onChange={() => setModelo(m)}
                />
                <span>
                  <strong>{MODELOS_ALCADA[m].titulo}</strong>
                  <br />
                  <small>{MODELOS_ALCADA[m].descricao}</small>
                </span>
              </label>
            ))}
          </div>
          <div style={{ display: 'flex', gap: 12, flexWrap: 'wrap' }}>
            <label style={{ display: 'flex', flexDirection: 'column', gap: 4, minWidth: 220 }}>
              <strong>Dono (aprova as faixas altas)</strong>
              <select
                className="tauze-input"
                value={dono}
                onChange={(e) => setDono(e.target.value)}
              >
                <option value="">Escolha...</option>
                {usuarios.map((u) => (
                  <option key={u.id} value={u.id}>
                    {nome(u)}
                  </option>
                ))}
              </select>
            </label>
            {precisaGerente && (
              <label style={{ display: 'flex', flexDirection: 'column', gap: 4, minWidth: 220 }}>
                <strong>Gerente</strong>
                <select
                  className="tauze-input"
                  value={gerente}
                  onChange={(e) => setGerente(e.target.value)}
                >
                  <option value="">Escolha...</option>
                  {usuarios.map((u) => (
                    <option key={u.id} value={u.id}>
                      {nome(u)}
                    </option>
                  ))}
                </select>
              </label>
            )}
          </div>
          <button
            type="button"
            className="primary-btn"
            style={{ alignSelf: 'flex-start' }}
            disabled={salvando}
            onClick={aplicar}
          >
            {salvando ? 'Aplicando...' : 'Aplicar modelo'}
          </button>
          <small>
            Quem lançou o pedido não aprova o próprio pedido. Você pode ajustar valores e
            aprovadores depois, em Nova Regra.
          </small>
        </div>
      )}
    </div>
  );
};

import React, { useState } from 'react';
import { createPortal } from 'react-dom';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { logAudit } from '../../utils/audit';
import { mensagemBrincoRepetido } from '../../utils/animalUtils';
import { soDigitos } from '../../utils/sisbov';

/** Erro de "a função ainda não existe no banco" (migration não aplicada): vira mensagem amigável. */
export function funcaoInexistente(err: { message?: string; code?: string } | null): boolean {
  if (!err) {
    return false;
  }
  return (
    err.code === 'PGRST202' ||
    err.code === '42883' ||
    /could not find the function|function .* does not exist/i.test(err.message ?? '')
  );
}

interface Props {
  animal: { id: string; brinco: string };
  tenantId: string;
  userId: string | null;
  onClose: () => void;
  /** Devolve o que mudou para a grade se atualizar sem recarregar. */
  onTrocado: (r: { tipo: 'MANEJO' | 'CHIP'; valor: string }) => void;
}

const campo: React.CSSProperties = {
  width: '100%',
  padding: '8px 12px',
  borderRadius: '8px',
  border: '1px solid hsl(var(--border))',
  background: 'hsl(var(--bg-card))',
  color: 'hsl(var(--text-main))',
  fontSize: '13px',
};

/**
 * Atalho "Trocar brinco" do curral (REB-35 item 3): brinco de manejo (número visível) ou chip
 * eletrônico, sempre com o motivo. O chip usa a RPC `trocar_brinco_eletronico` (migration do PCT-31,
 * pode ainda não estar aplicada: nesse caso avisa em vez de falhar).
 */
export const TrocarBrincoCurral: React.FC<Props> = ({
  animal,
  tenantId,
  userId,
  onClose,
  onTrocado,
}) => {
  const [tipo, setTipo] = useState<'MANEJO' | 'CHIP'>('MANEJO');
  const [novo, setNovo] = useState('');
  const [motivo, setMotivo] = useState('Perdeu o brinco');
  const [salvando, setSalvando] = useState(false);
  const [erro, setErro] = useState<string | null>(null);

  const salvar = async () => {
    const valor = novo.trim();
    if (!valor) {
      setErro('Informe o novo brinco.');
      return;
    }
    if (!motivo.trim()) {
      setErro('Informe o motivo da troca (perda, defeito...).');
      return;
    }
    setSalvando(true);
    setErro(null);
    try {
      if (tipo === 'CHIP') {
        const digitos = soDigitos(valor);
        if (digitos.length !== 15) {
          setErro('O chip (brinco eletrônico) tem 15 dígitos.');
          return;
        }
        const { data, error } = (await supabase.rpc('trocar_brinco_eletronico', {
          p_animal_id: animal.id,
          p_novo: digitos,
          p_motivo: motivo.trim(),
          p_tenant_id: tenantId,
        } as never)) as unknown as {
          data: { success?: boolean; error?: string } | null;
          error: { message?: string; code?: string } | null;
        };
        if (funcaoInexistente(error)) {
          setErro(
            'A troca de chip com motivo ainda não está disponível neste ambiente (atualização do banco pendente). Peça ao suporte para aplicá-la.'
          );
          return;
        }
        if (error) {
          setErro(
            mensagemBrincoRepetido(error.message) ?? error.message ?? 'Erro ao trocar o chip.'
          );
          return;
        }
        if (data && data.success === false) {
          setErro(data.error || 'O servidor recusou a troca do chip.');
          return;
        }
        toast.success(`Chip do animal #${animal.brinco} trocado.`);
        onTrocado({ tipo: 'CHIP', valor: digitos });
        onClose();
        return;
      }

      const { error } = await supabase
        .from('animais')
        .update({ brinco: valor })
        .eq('id', animal.id)
        .eq('tenant_id', tenantId);
      if (error) {
        setErro(
          mensagemBrincoRepetido(error.message) ?? error.message ?? 'Erro ao trocar o brinco.'
        );
        return;
      }
      await logAudit({
        tenant_id: tenantId,
        user_id: userId ?? undefined,
        action: 'TROCA_BRINCO_MANEJO',
        entity: 'animais',
        entity_id: animal.id,
        description: `Troca de brinco de manejo ${animal.brinco} → ${valor}: ${motivo.trim()}`,
        old_data: { brinco: animal.brinco },
        new_data: { brinco: valor, motivo: motivo.trim() },
      });
      toast.success(`Brinco #${animal.brinco} trocado para #${valor}.`);
      onTrocado({ tipo: 'MANEJO', valor });
      onClose();
    } catch (e) {
      setErro((e as Error)?.message || 'Erro ao trocar o brinco.');
    } finally {
      setSalvando(false);
    }
  };

  return createPortal(
    <div
      role="dialog"
      aria-modal="true"
      aria-label={`Trocar brinco do animal ${animal.brinco}`}
      style={{
        position: 'fixed',
        inset: 0,
        background: 'rgba(0,0,0,0.45)',
        zIndex: 10000,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
      }}
      onKeyDown={(e) => {
        if (e.key === 'Escape') {
          onClose();
        }
        if (e.key === 'Enter' && (e.target as HTMLElement).tagName !== 'SELECT') {
          e.preventDefault();
          salvar();
        }
      }}
    >
      <div
        style={{
          background: 'hsl(var(--bg-card))',
          borderRadius: '14px',
          padding: '20px',
          width: 'min(420px, 92vw)',
          border: '1px solid hsl(var(--border))',
          display: 'flex',
          flexDirection: 'column',
          gap: '12px',
        }}
      >
        <div style={{ fontSize: '14px', fontWeight: 900 }}>Trocar brinco do #{animal.brinco}</div>
        <select
          aria-label="O que trocar"
          style={campo}
          value={tipo}
          onChange={(e) => setTipo(e.target.value as 'MANEJO' | 'CHIP')}
        >
          <option value="MANEJO">Brinco de manejo (número visível)</option>
          <option value="CHIP">Brinco eletrônico (chip, 15 dígitos)</option>
        </select>
        <input
          aria-label="Novo brinco"
          autoFocus
          style={campo}
          placeholder={tipo === 'CHIP' ? 'Leia o chip ou digite os 15 dígitos' : 'Novo número'}
          value={novo}
          onChange={(e) => setNovo(e.target.value)}
        />
        <input
          aria-label="Motivo da troca"
          style={campo}
          placeholder="Motivo (perda, defeito...)"
          value={motivo}
          onChange={(e) => setMotivo(e.target.value)}
        />
        {erro && (
          <div role="alert" style={{ color: '#dc2626', fontSize: '12px', fontWeight: 700 }}>
            {erro}
          </div>
        )}
        <div style={{ display: 'flex', justifyContent: 'flex-end', gap: '8px' }}>
          <button
            type="button"
            onClick={onClose}
            className="glass-btn secondary"
            style={{ padding: '8px 14px', borderRadius: '10px', fontWeight: 700 }}
          >
            Cancelar
          </button>
          <button
            type="button"
            onClick={salvar}
            disabled={salvando}
            className="primary-btn"
            style={{ padding: '8px 16px', borderRadius: '10px', fontWeight: 800 }}
          >
            {salvando ? 'Salvando…' : 'Trocar brinco'}
          </button>
        </div>
      </div>
    </div>,
    document.body
  );
};

import React, { useEffect, useState } from 'react';
import { Shield } from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import { CampoNumero } from '../../../components/Form/CampoNumero';

interface RetentionPolicyModalProps {
  isOpen: boolean;
  onClose: () => void;
}

interface Prazos {
  dias_aviso: number;
  dias_somente_leitura: number;
  dias_suspensao: number;
}

const PADRAO: Prazos = { dias_aviso: 3, dias_somente_leitura: 7, dias_suspensao: 30 };

const campo: React.CSSProperties = {
  display: 'flex',
  flexDirection: 'column',
  gap: '6px',
};
const rotulo: React.CSSProperties = { fontSize: '12px', fontWeight: 700 };
const ajuda: React.CSSProperties = { fontSize: '12px', color: 'hsl(var(--text-muted))', margin: 0 };

/** Prazos da inadimplência (tabela `saas_billing_policy`, a mesma que o job de cobrança diária lê). */
export const RetentionPolicyModal: React.FC<RetentionPolicyModalProps> = ({ isOpen, onClose }) => {
  const [prazos, setPrazos] = useState<Prazos>(PADRAO);
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    if (!isOpen) {
      return;
    }
    void (async () => {
      const { data, error } = await supabase
        .from('saas_billing_policy')
        .select('dias_aviso, dias_somente_leitura, dias_suspensao')
        .maybeSingle();
      if (error) {
        toast.error('Não foi possível ler os prazos atuais.');
        return;
      }
      if (data) {
        setPrazos(data as Prazos);
      }
    })();
  }, [isOpen]);

  const numero = (valor: string) => Math.max(0, parseInt(valor, 10) || 0);

  const salvar = async () => {
    if (prazos.dias_somente_leitura < 1 || prazos.dias_suspensao <= prazos.dias_somente_leitura) {
      toast.error(
        'A suspensão precisa vir depois do prazo de somente consulta (que é de 1 dia ou mais).'
      );
      return;
    }
    setSaving(true);
    try {
      const { error } = await supabase
        .from('saas_billing_policy')
        .update({ ...prazos, updated_at: new Date().toISOString() })
        .eq('id', true);
      if (error) {
        toast.error('Não foi possível salvar os prazos.');
        return;
      }
      toast.success('Prazos salvos. Valem a partir da próxima cobrança diária.');
      onClose();
    } finally {
      setSaving(false);
    }
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={(e) => {
        e.preventDefault();
        void salvar();
      }}
      title="Prazos da inadimplência"
      subtitle="Quando o cliente é avisado, fica só em consulta e é bloqueado"
      icon={Shield}
      submitLabel="Salvar prazos"
      size="medium"
      loading={saving}
    >
      <div style={{ display: 'flex', flexDirection: 'column', gap: '24px' }}>
        <div style={campo}>
          <label style={rotulo} htmlFor="prazo-aviso">
            Aviso antes do vencimento (dias)
          </label>
          <CampoNumero
            casas={0}
            className=""
            id="prazo-aviso"
            min={0}
            value={prazos.dias_aviso}
            onChange={(e) => setPrazos({ ...prazos, dias_aviso: numero(e.target.value) })}
          />
          <p style={ajuda}>O cliente recebe o aviso de cobrança com esta antecedência.</p>
        </div>
        <div style={campo}>
          <label style={rotulo} htmlFor="prazo-leitura">
            Somente consulta após o vencimento (dias)
          </label>
          <CampoNumero
            casas={0}
            className=""
            id="prazo-leitura"
            min={1}
            value={prazos.dias_somente_leitura}
            onChange={(e) => setPrazos({ ...prazos, dias_somente_leitura: numero(e.target.value) })}
          />
          <p style={ajuda}>Depois disso o cliente só consulta; não grava nem exclui.</p>
        </div>
        <div style={campo}>
          <label style={rotulo} htmlFor="prazo-suspensao">
            Bloqueio após o vencimento (dias)
          </label>
          <CampoNumero
            casas={0}
            className=""
            id="prazo-suspensao"
            min={2}
            value={prazos.dias_suspensao}
            onChange={(e) => setPrazos({ ...prazos, dias_suspensao: numero(e.target.value) })}
          />
          <p style={ajuda}>Precisa ser maior que o prazo de somente consulta.</p>
        </div>
      </div>
    </SidePanel>
  );
};

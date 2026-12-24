import React from 'react';
import toast from 'react-hot-toast';
import { Save } from 'lucide-react';
import { supabase } from '../../../../lib/supabase';
import { mensagemAmigavel } from '../../../../utils/erros';

/** Grava as opções do site na linha única de configuração. Devolve se gravou. */
export const gravarConfiguracao = async (campos: Record<string, unknown>): Promise<boolean> => {
  const { data, error } = await supabase
    .from('system_settings')
    .update({ ...campos, updated_at: new Date().toISOString() })
    .eq('id', 1)
    .select('id');
  if (error || !data?.length) {
    toast.error(
      error
        ? mensagemAmigavel(error, 'Não foi possível salvar.')
        : 'Nada foi salvo. Confira se o seu acesso é de administrador do sistema.'
    );
    return false;
  }
  toast.success('Alterações publicadas.');
  return true;
};

export const Bloco: React.FC<{
  titulo: string;
  acao?: React.ReactNode;
  children: React.ReactNode;
}> = ({ titulo, acao, children }) => (
  <section
    style={{
      background: 'hsl(var(--bg-card))',
      border: '1px solid hsl(var(--border))',
      borderRadius: 16,
      padding: 24,
    }}
  >
    <div
      style={{
        display: 'flex',
        justifyContent: 'space-between',
        alignItems: 'center',
        gap: 16,
        marginBottom: 20,
      }}
    >
      <h3 style={{ fontSize: 16, fontWeight: 700, color: 'hsl(var(--text-primary))', margin: 0 }}>
        {titulo}
      </h3>
      {acao}
    </div>
    <div style={{ display: 'flex', flexDirection: 'column', gap: 18 }}>{children}</div>
  </section>
);

interface CampoSiteProps {
  id: string;
  rotulo: string;
  valor: string;
  mudar: (v: string) => void;
  aoSair?: () => void;
  exemplo?: string;
  ajuda?: string;
  linhas?: number;
}

export const CampoSite: React.FC<CampoSiteProps> = ({
  id,
  rotulo,
  valor,
  mudar,
  aoSair,
  exemplo,
  ajuda,
  linhas,
}) => {
  const comum = {
    id,
    className: 'tauze-input',
    value: valor,
    placeholder: exemplo,
    onBlur: aoSair,
    'aria-describedby': ajuda ? `${id}-ajuda` : undefined,
  };
  return (
    <div className="tauze-field-group">
      <label
        htmlFor={id}
        style={{
          display: 'block',
          fontSize: 13,
          fontWeight: 600,
          color: 'hsl(var(--text-secondary))',
          marginBottom: 6,
        }}
      >
        {rotulo}
      </label>
      {linhas ? (
        <textarea
          {...comum}
          rows={linhas}
          style={{ resize: 'vertical' }}
          onChange={(e) => mudar(e.target.value)}
        />
      ) : (
        <input {...comum} onChange={(e) => mudar(e.target.value)} />
      )}
      {ajuda && (
        <p
          id={`${id}-ajuda`}
          style={{ fontSize: 12, color: 'hsl(var(--text-muted))', margin: '6px 0 0' }}
        >
          {ajuda}
        </p>
      )}
    </div>
  );
};

export const BarraSalvar: React.FC<{ mudou: boolean; salvando: boolean; salvar: () => void }> = ({
  mudou,
  salvando,
  salvar,
}) => (
  <div
    style={{
      position: 'sticky',
      bottom: 20,
      marginTop: 24,
      background: 'hsl(var(--bg-card))',
      border: `1px solid ${mudou ? '#f59e0b' : 'hsl(var(--border))'}`,
      borderRadius: 16,
      padding: '14px 24px',
      display: 'flex',
      justifyContent: 'space-between',
      alignItems: 'center',
      gap: 16,
    }}
  >
    <span role="status" style={{ fontSize: 13, color: 'hsl(var(--text-secondary))' }}>
      {mudou ? 'Há alterações que ainda não foram publicadas.' : 'Tudo publicado.'}
    </span>
    <button
      type="button"
      className="primary-btn"
      onClick={salvar}
      disabled={salvando || !mudou}
      style={{ display: 'inline-flex', alignItems: 'center', gap: 8 }}
    >
      <Save size={16} />
      {salvando ? 'Salvando' : 'Publicar alterações'}
    </button>
  </div>
);

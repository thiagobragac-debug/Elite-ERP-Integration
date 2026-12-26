import React, { useCallback, useEffect, useState } from 'react';
import { confirmar } from '../../lib/dialogos';
import toast from 'react-hot-toast';
import { Copy, Trash2 } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { mensagemAmigavel } from '../../utils/erros';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';

// UX-11: chaves da API pública de leitura. A chave completa aparece UMA vez (no servidor fica só o hash).

interface Chave {
  id: string;
  nome: string;
  prefixo: string;
  escopos: string[];
  criado_em: string;
  ultimo_uso: string | null;
  revogada_em: string | null;
}

const dataHora = (v?: string | null) => (v ? new Date(v).toLocaleString('pt-BR') : 'nunca');

export const Integracoes: React.FC = () => {
  const [chaves, setChaves] = useState<Chave[] | null>(null);
  const [falhou, setFalhou] = useState(false);
  const [nome, setNome] = useState('');
  const [novaChave, setNovaChave] = useState<string | null>(null);
  const [salvando, setSalvando] = useState(false);
  const base = `${import.meta.env.VITE_SUPABASE_URL ?? ''}/functions/v1/api-v1`;

  const carregar = useCallback(async () => {
    const { data, error } = await supabase
      .from('api_keys')
      .select('id, nome, prefixo, escopos, criado_em, ultimo_uso, revogada_em')
      .order('criado_em', { ascending: false });
    if (error) {
      setFalhou(true);
      toast.error('Não foi possível carregar as chaves.');
      return;
    }
    setFalhou(false);
    setChaves((data ?? []) as Chave[]);
  }, []);

  useEffect(() => {
    queueMicrotask(() => void carregar());
  }, [carregar]);

  const criar = async () => {
    setSalvando(true);
    const { data, error } = await supabase.rpc('api_key_criar', { p_nome: nome });
    setSalvando(false);
    if (error) {
      toast.error(mensagemAmigavel(error, 'Não foi possível criar a chave.'));
      return;
    }
    setNovaChave((data as { chave: string }).chave);
    setNome('');
    await carregar();
  };

  const revogar = async (id: string) => {
    if (!(await confirmar('Revogar esta chave? Quem a usa deixa de ter acesso imediatamente.'))) {
      return;
    }
    const { error } = await supabase.rpc('api_key_revogar', { p_id: id });
    if (error) {
      toast.error(mensagemAmigavel(error, 'Não foi possível revogar a chave.'));
      return;
    }
    await carregar();
  };

  return (
    <div className="animate-slide-up">
      <header className="page-header">
        <Breadcrumb
          paths={[
            { label: 'Administração', href: '/admin/intelligence' },
            { label: 'Integrações' },
          ]}
        />
        <h1 className="page-title">Integrações</h1>
        <p className="page-subtitle">
          Chaves para sistemas externos lerem seus dados (somente leitura): animais, pesagens,
          contas a pagar e contas a receber.
        </p>
      </header>
      <div
        style={{ display: 'grid', gap: 20, maxWidth: 900, gridTemplateColumns: 'minmax(0, 1fr)' }}
      >
        <section className="glassmorphism-card" style={{ padding: 20, display: 'grid', gap: 10 }}>
          <h4 style={{ margin: 0 }}>Nova chave</h4>
          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
            <input
              className="tauze-input"
              value={nome}
              onChange={(e) => setNome(e.target.value)}
              placeholder="Nome (ex.: Planilha do contador)"
              aria-label="Nome da chave"
              style={{ flex: '1 1 240px' }}
            />
            <button
              type="button"
              className="glass-btn secondary"
              disabled={!nome.trim() || salvando}
              onClick={() => void criar()}
            >
              {salvando ? 'Criando…' : 'Criar chave'}
            </button>
          </div>
          {novaChave && (
            <div
              role="status"
              style={{ padding: 12, borderRadius: 12, border: '1px solid #16a34a' }}
            >
              <strong>Copie agora: esta chave não será mostrada de novo.</strong>
              <div style={{ display: 'flex', gap: 8, marginTop: 8, alignItems: 'center' }}>
                <code style={{ wordBreak: 'break-all' }}>{novaChave}</code>
                <button
                  type="button"
                  className="glass-btn secondary"
                  onClick={() => {
                    void navigator.clipboard.writeText(novaChave);
                    toast.success('Chave copiada.');
                  }}
                >
                  <Copy size={14} /> Copiar
                </button>
              </div>
            </div>
          )}
        </section>

        <section className="glassmorphism-card" style={{ padding: 20 }}>
          <h4 style={{ marginTop: 0 }}>Chaves</h4>
          {chaves === null ? (
            <p>{falhou ? 'Não foi possível carregar as chaves.' : 'Carregando…'}</p>
          ) : chaves.length === 0 ? (
            <p>Nenhuma chave criada.</p>
          ) : (
            <ul style={{ listStyle: 'none', margin: 0, padding: 0, display: 'grid', gap: 10 }}>
              {chaves.map((c) => (
                <li
                  key={c.id}
                  style={{
                    display: 'flex',
                    justifyContent: 'space-between',
                    gap: 12,
                    alignItems: 'center',
                  }}
                >
                  <span>
                    <strong>{c.nome}</strong> <code>{c.prefixo}…</code>
                    <small style={{ display: 'block', color: 'hsl(var(--text-muted))' }}>
                      Criada em {dataHora(c.criado_em)} · último uso {dataHora(c.ultimo_uso)}
                      {c.revogada_em ? ` · revogada em ${dataHora(c.revogada_em)}` : ''}
                    </small>
                  </span>
                  {!c.revogada_em && (
                    <button
                      type="button"
                      className="glass-btn secondary"
                      onClick={() => void revogar(c.id)}
                    >
                      <Trash2 size={14} /> Revogar
                    </button>
                  )}
                </li>
              ))}
            </ul>
          )}
        </section>

        <section className="glassmorphism-card" style={{ padding: 20 }}>
          <h4 style={{ marginTop: 0 }}>Como usar</h4>
          <p style={{ margin: 0 }}>
            Envie o header <code>x-api-key</code> com a chave:
          </p>
          <pre style={{ overflowX: 'auto', fontSize: 12 }}>{`GET ${base}/animais?limit=100&offset=0
GET ${base}/pesagens
GET ${base}/contas-pagar
GET ${base}/contas-receber`}</pre>
          <p style={{ margin: 0, fontSize: 12, color: 'hsl(var(--text-muted))' }}>
            Limite de 120 chamadas por minuto por chave (máximo de 500 linhas por chamada).
          </p>
        </section>
      </div>
    </div>
  );
};

export default Integracoes;

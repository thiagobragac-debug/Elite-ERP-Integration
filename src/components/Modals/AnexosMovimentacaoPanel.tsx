import React, { useCallback, useEffect, useRef, useState } from 'react';
import { Paperclip, Upload, Trash2, Download } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { SidePanel } from '../Layout/SidePanel';
import { usePermissions } from '../../hooks/usePermissions';
import { formatDateBR } from '../../utils/date';

interface Anexo {
  id: string;
  nome: string;
  caminho: string;
  tamanho: number | null;
  created_at: string;
}

const BUCKET = 'estoque-anexos';
const MAX_BYTES = 10 * 1024 * 1024;
const TIPOS_OK = ['application/pdf', 'image/jpeg', 'image/png', 'image/webp'];

const kb = (n: number | null) =>
  n ? `${Math.max(1, Math.round(n / 1024)).toLocaleString('pt-BR')} KB` : '';
const nomeSeguro = (n: string) =>
  n
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .replace(/[^A-Za-z0-9._-]+/g, '_')
    .slice(-80);

/** EST-22: foto ou documento da perda/vencimento. Arquivo no Storage privado, vínculo em movimentacoes_anexos. */
export const AnexosMovimentacaoPanel: React.FC<{
  titulo: { id: string; descricao?: string | null } | null;
  onClose: () => void;
}> = ({ titulo, onClose }) => {
  const { activeTenantId } = useTenant();
  const { can } = usePermissions();
  const podeEscrever = can('logistica', 'write');
  const [anexos, setAnexos] = useState<Anexo[]>([]);
  const [enviando, setEnviando] = useState(false);
  const input = useRef<HTMLInputElement>(null);

  const carregar = useCallback(async () => {
    if (!titulo || !activeTenantId) {
      return;
    }
    const { data } = await supabase
      .from('movimentacoes_anexos')
      .select('id, nome, caminho, tamanho, created_at')
      .eq('tenant_id', activeTenantId)
      .eq('movimentacao_id', titulo.id)
      .order('created_at', { ascending: false });
    setAnexos((data as Anexo[]) || []);
  }, [titulo, activeTenantId]);

  useEffect(() => {
    queueMicrotask(() => {
      setAnexos([]);
      carregar();
    });
  }, [carregar]);

  const enviar = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const arquivo = e.target.files?.[0];
    e.target.value = '';
    if (!arquivo || !titulo || !activeTenantId) {
      return;
    }
    if (arquivo.size > MAX_BYTES) {
      return toast.error('Arquivo grande demais (máximo 10 MB).');
    }
    if (!TIPOS_OK.includes(arquivo.type)) {
      return toast.error('Envie foto (JPG/PNG/WEBP) ou PDF.');
    }
    setEnviando(true);
    try {
      const caminho = `${activeTenantId}/${titulo.id}/${Date.now()}_${nomeSeguro(arquivo.name)}`;
      const up = await supabase.storage
        .from(BUCKET)
        .upload(caminho, arquivo, { contentType: arquivo.type });
      if (up.error) {
        throw up.error;
      }
      const { error } = await supabase.from('movimentacoes_anexos').insert({
        tenant_id: activeTenantId,
        movimentacao_id: titulo.id,
        nome: arquivo.name,
        caminho,
        tamanho: arquivo.size,
        mime: arquivo.type,
      });
      if (error) {
        await supabase.storage.from(BUCKET).remove([caminho]); // não deixa arquivo órfão
        throw error;
      }
      toast.success('Anexo enviado.');
      carregar();
    } catch (err) {
      console.error('[Anexos] Erro ao enviar:', err);
      toast.error('Não foi possível enviar o anexo.');
    } finally {
      setEnviando(false);
    }
  };

  const baixar = async (a: Anexo) => {
    const { data, error } = await supabase.storage
      .from(BUCKET)
      .createSignedUrl(a.caminho, 60, { download: a.nome });
    if (error || !data?.signedUrl) {
      return toast.error('Não foi possível abrir o anexo.');
    }
    window.open(data.signedUrl, '_blank', 'noopener');
  };

  const excluir = async (a: Anexo) => {
    const { error } = await supabase.from('movimentacoes_anexos').delete().eq('id', a.id);
    if (error) {
      return toast.error('Não foi possível excluir o anexo.');
    }
    await supabase.storage.from(BUCKET).remove([a.caminho]);
    carregar();
  };

  return (
    <SidePanel
      size="medium"
      isOpen={!!titulo}
      onClose={onClose}
      onSubmit={(e) => e?.preventDefault?.()}
      title="Anexos da movimentação"
      subtitle={titulo?.descricao || ''}
      icon={Paperclip}
      hideSubmit={true}
      cancelLabel="FECHAR"
    >
      <section className="tauze-form-section">
        {podeEscrever && (
          <button
            type="button"
            className="glass-btn secondary"
            disabled={enviando}
            onClick={() => input.current?.click()}
          >
            <Upload size={16} /> {enviando ? 'ENVIANDO...' : 'ANEXAR ARQUIVO'}
          </button>
        )}
        <input
          ref={input}
          type="file"
          accept=".pdf,.jpg,.jpeg,.png,.webp"
          style={{ display: 'none' }}
          onChange={enviar}
        />
        <p style={{ fontSize: 11, color: 'hsl(var(--text-muted))', margin: '8px 0 14px' }}>
          Foto da perda, nota ou laudo · imagem ou PDF · até 10 MB.
        </p>
        {anexos.length === 0 ? (
          <div style={{ fontSize: 13, color: 'hsl(var(--text-muted))' }}>
            Nenhum anexo nesta movimentação.
          </div>
        ) : (
          <div
            style={{ border: '1px solid hsl(var(--border))', borderRadius: 12, overflow: 'hidden' }}
          >
            {anexos.map((a) => (
              <div
                key={a.id}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: 10,
                  padding: '10px 14px',
                  borderBottom: '1px solid hsl(var(--border))',
                  fontSize: 12,
                }}
              >
                <div style={{ flex: 1 }}>
                  <div style={{ fontWeight: 700 }}>{a.nome}</div>
                  <div style={{ color: 'hsl(var(--text-muted))' }}>
                    {formatDateBR(a.created_at)} {kb(a.tamanho) && `· ${kb(a.tamanho)}`}
                  </div>
                </div>
                <button
                  type="button"
                  className="action-dot info"
                  title="Abrir / baixar"
                  onClick={() => baixar(a)}
                >
                  <Download size={16} />
                </button>
                {podeEscrever && (
                  <button
                    type="button"
                    className="action-dot delete"
                    title="Excluir"
                    onClick={() => excluir(a)}
                  >
                    <Trash2 size={16} />
                  </button>
                )}
              </div>
            ))}
          </div>
        )}
      </section>
    </SidePanel>
  );
};

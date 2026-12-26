import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { FileText } from 'lucide-react';
import { SidePanel } from '../../components/Layout/SidePanel';
import { useTenantFarm } from '../../contexts/TenantContext';
import { quemEnvia, type LinhaPendente } from '../../utils/harasRegistros';
import { getTodayStr } from '../../utils/date';
import { guardarDocumentoDaCompra } from './gravarArquivos';
import { useGravarRegistro } from './useRegistrosDoHaras';
import { useRelerReproducao } from './useReproducaoDoHaras';

/** Nota fiscal ou laudo que faltou anexar na compra do embrião. Quem não vai ter o papel tira da lista. */
export const PainelDoPapelDaCompra: React.FC<{ linha: LinhaPendente; aoFechar: () => void }> = ({
  linha,
  aoFechar,
}) => {
  const { activeTenantId } = useTenantFarm();
  const reler = useRelerReproducao();
  const { gravar, salvando } = useGravarRegistro();
  const [arquivo, setArquivo] = useState<File | null>(null);
  const [semPapel, setSemPapel] = useState(false);
  const [enviando, setEnviando] = useState(false);
  const [item] = linha.itens;
  const quem = quemEnvia(linha, getTodayStr());

  const salvar = async () => {
    if (semPapel) {
      const ok = await gravar(
        'haras_registro_enviar',
        {
          p_itens: [{ tipo: linha.tipo, compra_id: item.compra_id }],
          p_dados: { enviado_em: null, dispensado: true, protocolo: '', observacao: '' },
        },
        'Marcado: não vai ter este papel.'
      );
      if (ok) {
        aoFechar();
      }
      return;
    }
    if (!arquivo || !activeTenantId || !item.compra_id) {
      toast.error('Escolha o arquivo.');
      return;
    }
    setEnviando(true);
    try {
      await guardarDocumentoDaCompra(
        activeTenantId,
        item.compra_id,
        linha.tipo === 'nota_compra' ? 'nota' : 'laudo',
        arquivo
      );
      toast.success('Documento guardado.');
      reler();
      aoFechar();
    } catch (err) {
      toast.error((err as Error).message);
    } finally {
      setEnviando(false);
    }
  };

  return (
    <SidePanel
      isOpen
      size="medium"
      onClose={aoFechar}
      onSubmit={(e) => {
        e.preventDefault();
        void salvar();
      }}
      title={linha.titulo}
      subtitle={[quem.principal, quem.apoio].filter(Boolean).join(' · ')}
      icon={FileText}
      submitLabel={semPapel ? 'Gravar' : 'Guardar'}
      loading={salvando || enviando}
    >
      <section className="tauze-form-section haras-campos">
        <div>
          <span className="tauze-label" id="papel-da-compra">
            O que fazer
          </span>
          <div className="haras-opcoes" role="group" aria-labelledby="papel-da-compra">
            <button type="button" aria-pressed={!semPapel} onClick={() => setSemPapel(false)}>
              Anexar
            </button>
            <button type="button" aria-pressed={semPapel} onClick={() => setSemPapel(true)}>
              Não vou ter
            </button>
          </div>
        </div>
        {semPapel ? (
          <p className="haras-vazio">
            Sai das pendências. Confira antes com a associação: ela pode pedir na hora de registrar
            o potro.
          </p>
        ) : (
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="papel-arquivo">
              Arquivo, em PDF ou foto, até 10 MB
            </label>
            <input
              id="papel-arquivo"
              className="tauze-input"
              type="file"
              accept=".pdf,.jpg,.jpeg,.png,.webp"
              onChange={(e) => setArquivo(e.target.files?.[0] ?? null)}
            />
          </div>
        )}
      </section>
    </SidePanel>
  );
};

import React from 'react';
import { useConfirm } from '../../contexts/ConfirmContext';
import { FreightForm } from '../../pages/Fleet/components/Freights';
import { useFreights } from '../../pages/Fleet/hooks/useFreights';

/**
 * Formulário de frete da Frota aberto por cima da compra ou do romaneio, já com a origem escolhida.
 * Carregado sob demanda (React.lazy) para não pesar na tela que o chama.
 */
const FretePainel: React.FC<{
  compraId?: string | null;
  romaneioId?: string | null;
  onClose: () => void;
}> = ({ compraId, romaneioId, onClose }) => {
  const { opcoes, opcoesProntas, salvar, salvando } = useFreights();
  const { confirm } = useConfirm();

  if (!opcoesProntas) {
    return null;
  }

  return (
    <FreightForm
      key={`fr-${compraId || romaneioId}`}
      isOpen={true}
      item={null}
      venc={null}
      opcoes={opcoes}
      origemInicial={{ compra: compraId || undefined, romaneio: romaneioId || undefined }}
      isSaving={salvando}
      onClose={onClose}
      onSubmit={(d) =>
        salvar(d, {
          onSuccess: onClose,
          onError: async (err: any) => {
            if (!String(err?.message || '').startsWith('FRETE_POSSIVEL_DUPLICADO')) {
              return;
            }
            const ok = await confirm({
              title: 'Este frete já pode estar na compra',
              description:
                'O lote escolhido tem uma compra recente com o frete já somado no custo dos animais. Lançar o mesmo frete aqui conta o valor duas vezes. É outro frete?',
              confirmText: 'Sim, é outro frete',
              cancelText: 'Voltar',
              variant: 'warning',
            });
            if (ok) {
              salvar({ ...d, confirma_outro_frete: true }, { onSuccess: onClose });
            }
          },
        })
      }
    />
  );
};

export default FretePainel;

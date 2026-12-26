/**
 * Payment Modal Component
 * Handles batch liquidation and history modals
 */

import { quantos } from '../../../lib/concordar';
import React from 'react';
import { Check } from 'lucide-react';
import { BarraDeSelecao } from '../../../components/DataTable/BarraDeSelecao';
import { BatchLiquidationModal } from '../../../components/Modals/BatchLiquidationModal';
import { HistoryModal } from '../../../components/Modals/HistoryModal';
import type { Account, HistoryItem } from './types';

interface PaymentModalProps {
  isBatchModalOpen: boolean;
  onCloseBatchModal: () => void;
  selectedBill: Account | null;
  selectedItems: (string | number)[];
  onBatchSuccess: () => void;
  isHistoryModalOpen: boolean;
  onCloseHistoryModal: () => void;
  historyItems: HistoryItem[];
  historyLoading: boolean;
  onClearSelection: () => void;
  onOpenBatchModal: () => void;
}

export const PaymentModal: React.FC<PaymentModalProps> = ({
  isBatchModalOpen,
  onCloseBatchModal,
  selectedBill,
  selectedItems,
  onBatchSuccess,
  isHistoryModalOpen,
  onCloseHistoryModal,
  historyItems,
  historyLoading,
  onClearSelection,
  onOpenBatchModal,
}) => {
  return (
    <>
      <BatchLiquidationModal
        isOpen={isBatchModalOpen}
        onClose={onCloseBatchModal}
        onSuccess={onBatchSuccess}
        selectedIds={selectedBill ? [selectedBill.id] : selectedItems}
        type="payable"
        title={selectedBill ? 'Pagar título' : 'Pagar em lote'}
        subtitle={
          selectedBill
            ? selectedBill.descricao
            : `${quantos(selectedItems.length, 'título selecionado', 'títulos selecionados')}.`
        }
      />

      <HistoryModal
        isOpen={isHistoryModalOpen}
        onClose={onCloseHistoryModal}
        title="Dossiê do Título"
        subtitle="Rastreabilidade completa da obrigação financeira"
        items={historyItems}
        loading={historyLoading}
      />

      <BarraDeSelecao
        total={selectedItems.length}
        nome={['Título selecionado', 'Títulos selecionados']}
        aoCancelar={onClearSelection}
        principal={{
          rotulo: 'Liquidar em lote',
          icone: <Check size={18} />,
          aoClicar: onOpenBatchModal,
        }}
      />
    </>
  );
};

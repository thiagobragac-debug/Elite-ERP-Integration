import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';

// o 1º import dinâmico do exceljs (945 KB) é lento sob carga: dá folga aos testes de planilha
vi.setConfig({ testTimeout: 30000 });
import { exportToBrazilianCSV, exportToCSV, exportToExcel, exportToPDF } from './export';

// Create mock instances that will be shared
const mockDoc = {
  setFillColor: vi.fn(),
  rect: vi.fn(),
  setTextColor: vi.fn(),
  setFontSize: vi.fn(),
  text: vi.fn(),
  setPage: vi.fn(),
  save: vi.fn(),
  internal: {
    getNumberOfPages: vi.fn().mockReturnValue(1),
    pageSize: {
      getWidth: vi.fn().mockReturnValue(297),
      getHeight: vi.fn().mockReturnValue(210),
    },
  },
};

// Mock dependencies
vi.mock('jspdf', () => ({
  jsPDF: vi.fn(function (this: any) {
    return mockDoc;
  }),
}));

vi.mock('jspdf-autotable', () => ({
  default: vi.fn(),
}));

vi.mock('react-hot-toast', () => ({
  default: {
    error: vi.fn(),
  },
}));

// Import mocked modules after mocking
import { jsPDF } from 'jspdf';
import autoTable from 'jspdf-autotable';
import toast from 'react-hot-toast';

describe('exportToCSV', () => {
  let createElementSpy: any;
  let appendChildSpy: any;
  let removeChildSpy: any;
  let clickSpy: any;
  let createObjectURLSpy: any;
  let blobSpy: any;
  let capturedBlobContent: string = '';

  beforeEach(() => {
    // Setup DOM mocks
    clickSpy = vi.fn();
    const mockLink = {
      setAttribute: vi.fn(),
      click: clickSpy,
      style: {},
    };

    createElementSpy = vi.spyOn(document, 'createElement').mockReturnValue(mockLink as any);
    appendChildSpy = vi
      .spyOn(document.body, 'appendChild')
      .mockImplementation(() => mockLink as any);
    removeChildSpy = vi
      .spyOn(document.body, 'removeChild')
      .mockImplementation(() => mockLink as any);

    createObjectURLSpy = vi.spyOn(URL, 'createObjectURL').mockReturnValue('blob:mock-url');

    // Mock Blob constructor
    blobSpy = vi.spyOn(global, 'Blob').mockImplementation(function (
      this: any,
      content: any[],
      options?: any
    ) {
      capturedBlobContent = content[0];
      return { content, options, type: options?.type || '' };
    } as any);

    vi.clearAllMocks();
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  it('should export data to CSV with correct format', () => {
    const testData = [
      { name: 'John Doe', age: 30, city: 'São Paulo' },
      { name: 'Jane Smith', age: 25, city: 'Rio de Janeiro' },
    ];
    const filename = 'test-export';

    exportToCSV(testData, filename);

    expect(blobSpy).toHaveBeenCalled();
    expect(capturedBlobContent).toContain('name;age;city');
    expect(capturedBlobContent).toContain('"John Doe";"30";"São Paulo"');
    expect(capturedBlobContent).toContain('"Jane Smith";"25";"Rio de Janeiro"');
    expect(createElementSpy).toHaveBeenCalledWith('a');
    expect(clickSpy).toHaveBeenCalled();
  });

  it('should start with a UTF-8 BOM so Brazilian Excel reads accents correctly', () => {
    exportToCSV([{ nome: 'Ação' }], 'test');
    expect(capturedBlobContent.charCodeAt(0)).toBe(0xfeff);
  });

  it('should neutralize spreadsheet formula injection in text cells', () => {
    exportToCSV([{ a: '=HYPERLINK("http://x")', b: '+cmd', c: '-cmd', d: '@SUM(A1)' }], 'test');
    expect(capturedBlobContent).toContain('"\'=HYPERLINK(""http://x"")"');
    expect(capturedBlobContent).toContain('"\'+cmd"');
    expect(capturedBlobContent).toContain('"\'-cmd"');
    expect(capturedBlobContent).toContain('"\'@SUM(A1)"');
  });

  it('should not alter real negative or signed numbers', () => {
    exportToCSV([{ n: -5, s: '-5,2', p: '+3' }], 'test');
    expect(capturedBlobContent).toContain('"-5";"-5,2";"+3"');
  });

  it('relatório: zero sai como 0, traço e número com unidade não viram texto com apóstrofo', () => {
    exportToBrazilianCSV(
      [{ n: 0, v: '-R$ 1.234,50', g: '+12,5 kg', t: '---', f: '=1+1' }],
      ['n', 'v', 'g', 't', 'f'].map((k) => ({ header: k === 'f' ? 'Fim; "x"' : k, accessor: k })),
      'Teste'
    );
    expect(capturedBlobContent).toContain('"0";"-R$ 1.234,50";"+12,5 kg";"---";"\'=1+1"');
    expect(capturedBlobContent).toContain('"Fim; ""x"""');
  });

  it('planilha diz de onde e de quando são os números, e valor negativo entra como número', () => {
    exportToBrazilianCSV(
      [{ v: '-R$\u00a01.234,50' }, { v: '\u2212R$\u00a010,00' }],
      [{ header: 'Valor', accessor: 'v' }],
      'Teste',
      [
        ['Fazenda', 'Boa Vista'],
        ['Período', '01/12/2026 a 31/12/2026'],
      ]
    );
    const linhas = capturedBlobContent.replace('\uFEFF', '').split('\n');
    expect(linhas[0]).toBe('"Fazenda";"Boa Vista"');
    expect(linhas[1]).toBe('"Período";"01/12/2026 a 31/12/2026"');
    expect(linhas[2]).toMatch(/^"Gerado em";"\d/);
    expect(linhas.slice(3)).toEqual(['', '"Valor"', '"-R$ 1.234,50"', '"-R$ 10,00"']);
  });

  it('should handle empty array by showing error toast', () => {
    exportToCSV([], 'test');
    expect(toast.error).toHaveBeenCalledWith('Não há dados para exportar.');
    expect(createElementSpy).not.toHaveBeenCalled();
  });

  it('should handle null data by showing error toast', () => {
    exportToCSV(null as any, 'test');
    expect(toast.error).toHaveBeenCalledWith('Não há dados para exportar.');
  });

  it('should handle undefined data by showing error toast', () => {
    exportToCSV(undefined as any, 'test');
    expect(toast.error).toHaveBeenCalledWith('Não há dados para exportar.');
  });

  it('should escape quotes in CSV values', () => {
    const testData = [{ description: 'Product "Premium" Edition' }];
    exportToCSV(testData, 'test');
    expect(capturedBlobContent).toContain('Product ""Premium"" Edition');
  });

  it('should handle null and undefined values in data', () => {
    const testData = [{ name: 'John', age: null, city: undefined }];
    exportToCSV(testData, 'test');
    expect(capturedBlobContent).toContain('""');
  });

  it('should include date in filename', () => {
    const testData = [{ name: 'Test' }];
    exportToCSV(testData, 'export-test');

    const linkElement = createElementSpy.mock.results[0].value;
    const setAttributeCalls = linkElement.setAttribute.mock.calls;
    const downloadCall = setAttributeCalls.find((call: any) => call[0] === 'download');
    expect(downloadCall[1]).toMatch(/export-test_\d{4}-\d{2}-\d{2}\.csv/);
  });

  it('should handle data with special characters', () => {
    const testData = [{ name: 'José, Maria & João', description: 'Special chars: @#$%' }];
    exportToCSV(testData, 'test');
    expect(capturedBlobContent).toContain('José, Maria & João');
    expect(capturedBlobContent).toContain('Special chars: @#$%');
  });

  it('should handle data with numeric values', () => {
    const testData = [{ id: 1, price: 99.99, quantity: 10 }];
    exportToCSV(testData, 'test');
    expect(capturedBlobContent).toContain('"1";"99,99";"10"');
  });
});

describe('exportToExcel', () => {
  let blobs: Blob[];
  let link: { href: string; download: string; click: ReturnType<typeof vi.fn> };

  beforeEach(() => {
    vi.clearAllMocks();
    blobs = [];
    link = { href: '', download: '', click: vi.fn() };
    const realCreate = document.createElement.bind(document);
    vi.spyOn(document, 'createElement').mockImplementation(((tag: string) =>
      tag === 'a' ? link : realCreate(tag)) as any);
    vi.spyOn(document.body, 'appendChild').mockImplementation((n: any) => n);
    vi.spyOn(document.body, 'removeChild').mockImplementation((n: any) => n);
    vi.spyOn(URL, 'createObjectURL').mockImplementation((b: any) => {
      blobs.push(b);
      return 'blob:mock-url';
    });
    vi.spyOn(URL, 'revokeObjectURL').mockImplementation(() => undefined);
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  const lerBlob = async (b: Blob) => {
    const { lerMatrizXlsx } = await import('./planilha');
    return lerMatrizXlsx(await b.arrayBuffer());
  };

  it('gera um .xlsx real com as colunas e valores e dispara o download', async () => {
    const testData = [
      { animal_id: 'A001', breed: 'Nelore', weight: 450 },
      { animal_id: 'A002', breed: 'Angus', weight: 480 },
    ];

    await exportToExcel(testData, 'animals-export');

    expect(link.click).toHaveBeenCalledTimes(1);
    expect(blobs).toHaveLength(1);
    expect(blobs[0].type).toBe('application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    expect(await lerBlob(blobs[0])).toEqual([
      ['animal_id', 'breed', 'weight'],
      ['A001', 'Nelore', 450],
      ['A002', 'Angus', 480],
    ]);
  });

  it('should handle empty array by showing error toast', async () => {
    await exportToExcel([], 'test');
    expect(toast.error).toHaveBeenCalledWith('Não há dados para exportar.');
    expect(link.click).not.toHaveBeenCalled();
  });

  it('should handle null data by showing error toast', async () => {
    await exportToExcel(null as any, 'test');
    expect(toast.error).toHaveBeenCalledWith('Não há dados para exportar.');
  });

  it('should handle undefined data by showing error toast', async () => {
    await exportToExcel(undefined as any, 'test');
    expect(toast.error).toHaveBeenCalledWith('Não há dados para exportar.');
  });

  it('preserva tipos: texto, número, booleano e nulo (célula vazia)', async () => {
    await exportToExcel(
      [{ name: 'Test', id: 123, active: true, weight: 456.78, notes: null }],
      'mixed-data'
    );
    expect((await lerBlob(blobs[0]))[1]).toEqual(['Test', 123, true, 456.78, '']);
  });

  it('should include date in filename', async () => {
    await exportToExcel([{ name: 'Test' }], 'test-export');
    expect(link.download).toMatch(/^test-export_\d{4}-\d{2}-\d{2}\.xlsx$/);
  });

  it('should handle large dataset', async () => {
    const largeData = Array.from({ length: 1000 }, (_, i) => ({ id: i, name: `Item ${i}` }));
    await exportToExcel(largeData, 'large-export');
    expect(await lerBlob(blobs[0])).toHaveLength(1001);
  });

  it('objetos aninhados viram texto JSON', async () => {
    await exportToExcel([{ id: 1, details: { color: 'red' } }], 'nested-data');
    expect((await lerBlob(blobs[0]))[1]).toEqual([1, '{"color":"red"}']);
  });
});

describe('exportToPDF', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    // Reset mock implementation for page count
    mockDoc.internal.getNumberOfPages.mockReturnValue(1);
  });

  it('should export data to PDF with correct table structure', async () => {
    const testData = [
      { name: 'John', age: 30, city: 'São Paulo' },
      { name: 'Jane', age: 25, city: 'Rio' },
    ];

    await exportToPDF(testData, 'test-report', 'User Report');

    expect(jsPDF).toHaveBeenCalledWith({
      orientation: 'landscape',
      unit: 'mm',
      format: 'a4',
    });

    expect(autoTable).toHaveBeenCalled();
    const autoTableArgs = vi.mocked(autoTable).mock.calls[0];
    expect(autoTableArgs[1].head).toEqual([['name', 'age', 'city']]);
    expect(autoTableArgs[1].body).toEqual([
      ['John', 30, 'São Paulo'],
      ['Jane', 25, 'Rio'],
    ]);
  });

  it('should handle empty array by showing error toast', async () => {
    await exportToPDF([], 'test', 'Test Report');
    expect(toast.error).toHaveBeenCalledWith('Não há dados para exportar.');
    expect(jsPDF).not.toHaveBeenCalled();
  });

  it('should handle null data by showing error toast', async () => {
    await exportToPDF(null as any, 'test', 'Test Report');
    expect(toast.error).toHaveBeenCalledWith('Não há dados para exportar.');
  });

  it('should handle undefined data by showing error toast', async () => {
    await exportToPDF(undefined as any, 'test', 'Test Report');
    expect(toast.error).toHaveBeenCalledWith('Não há dados para exportar.');
  });

  it('should create PDF with header design', async () => {
    const testData = [{ name: 'Test' }];
    await exportToPDF(testData, 'test', 'Test Report');

    expect(mockDoc.setFillColor).toHaveBeenCalledWith(15, 23, 42);
    expect(mockDoc.rect).toHaveBeenCalledWith(0, 0, 297, 40, 'F');
    expect(mockDoc.setTextColor).toHaveBeenCalledWith(255, 255, 255);
    expect(mockDoc.setFontSize).toHaveBeenCalledWith(22);
    expect(mockDoc.text).toHaveBeenCalledWith('Tauze ERP', 14, 18);
  });

  it('should include report title and timestamp in header', async () => {
    const testData = [{ id: 1 }];
    await exportToPDF(testData, 'finance', 'Financial Report');

    const textCalls = mockDoc.text.mock.calls;
    const titleCall = textCalls.find((call: any) => call[0].includes('FINANCIAL REPORT'));
    const timestampCall = textCalls.find((call: any) => call[0].includes('GERADO EM:'));

    expect(titleCall).toBeDefined();
    expect(timestampCall).toBeDefined();
  });

  it('should configure autoTable with correct styling', async () => {
    const testData = [{ col1: 'value1', col2: 'value2' }];
    await exportToPDF(testData, 'test', 'Test');

    const autoTableArgs = vi.mocked(autoTable).mock.calls[0];
    const config = autoTableArgs[1];

    expect(config.startY).toBe(45);
    expect(config.theme).toBe('striped');
    expect(config.headStyles.fillColor).toEqual([15, 23, 42]);
    expect(config.headStyles.textColor).toEqual([255, 255, 255]);
    expect(config.headStyles.fontSize).toBe(10);
    expect(config.headStyles.fontStyle).toBe('bold');
    expect(config.headStyles.halign).toBe('center');
  });

  it('should add footer with page numbers', async () => {
    mockDoc.internal.getNumberOfPages.mockReturnValue(3);
    const testData = [{ id: 1 }];

    await exportToPDF(testData, 'test', 'Test');

    expect(mockDoc.setPage).toHaveBeenCalledTimes(3);
    expect(mockDoc.setPage).toHaveBeenCalledWith(1);
    expect(mockDoc.setPage).toHaveBeenCalledWith(2);
    expect(mockDoc.setPage).toHaveBeenCalledWith(3);

    const footerTextCalls = mockDoc.text.mock.calls.filter((call: any) =>
      call[0].includes('Página')
    );
    expect(footerTextCalls.length).toBeGreaterThan(0);
  });

  it('should handle different table structures', async () => {
    const testData1 = [
      { a: 1, b: 2 },
      { a: 3, b: 4 },
    ];
    await exportToPDF(testData1, 'simple', 'Simple Table');

    const autoTableArgs1 = vi.mocked(autoTable).mock.calls[0];
    expect(autoTableArgs1[1].head).toEqual([['a', 'b']]);
    expect(autoTableArgs1[1].body).toEqual([
      [1, 2],
      [3, 4],
    ]);

    vi.clearAllMocks();

    const testData2 = [{ name: 'John', age: 30, city: 'SP', country: 'BR' }];
    await exportToPDF(testData2, 'complex', 'Complex Table');

    const autoTableArgs2 = vi.mocked(autoTable).mock.calls[0];
    expect(autoTableArgs2[1].head).toEqual([['name', 'age', 'city', 'country']]);
    expect(autoTableArgs2[1].body).toEqual([['John', 30, 'SP', 'BR']]);
  });

  it('should format data with null and undefined values', async () => {
    const testData = [{ name: 'Test', value: null, status: undefined }];
    await exportToPDF(testData, 'test', 'Test');

    const autoTableArgs = vi.mocked(autoTable).mock.calls[0];
    expect(autoTableArgs[1].body).toEqual([['Test', null, undefined]]);
  });

  it('should handle single row data', async () => {
    const testData = [{ id: 1, name: 'Single Row' }];
    await exportToPDF(testData, 'single', 'Single Row Report');

    expect(autoTable).toHaveBeenCalled();
    expect(mockDoc.save).toHaveBeenCalled();
  });

  it('should handle data with many columns', async () => {
    const testData = [
      {
        col1: 'A',
        col2: 'B',
        col3: 'C',
        col4: 'D',
        col5: 'E',
        col6: 'F',
        col7: 'G',
        col8: 'H',
        col9: 'I',
        col10: 'J',
      },
    ];

    await exportToPDF(testData, 'wide', 'Wide Table');

    const autoTableArgs = vi.mocked(autoTable).mock.calls[0];
    expect(autoTableArgs[1].head[0].length).toBe(10);
  });

  it('should include date in filename', async () => {
    const testData = [{ name: 'Test' }];
    await exportToPDF(testData, 'report', 'Report');

    const saveArgs = mockDoc.save.mock.calls[0];
    expect(saveArgs[0]).toMatch(/report_\d{4}-\d{2}-\d{2}\.pdf/);
  });

  it('should use landscape orientation for wide tables', async () => {
    const testData = [{ a: 1 }];
    await exportToPDF(testData, 'test', 'Test');

    expect(jsPDF).toHaveBeenCalledWith(expect.objectContaining({ orientation: 'landscape' }));
  });
});

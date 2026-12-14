// The public page has no PDF export; this stands in for pdf.ts (and pdf-lib) in the share build.
export interface ExportOptions {
  notes: boolean;
  ideas: boolean;
  attachments: boolean;
}
export async function buildItineraryPdf(..._: unknown[]): Promise<Uint8Array> {
  throw new Error('Not available on a shared page');
}
export const pdfFileName = (..._: unknown[]) => 'itinerary.pdf';

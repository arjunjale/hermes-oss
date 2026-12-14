/**
 * Notes are stored as Markdown (the editor formats it live). Places that print plain text,
 * like the PDF, use this: formatting marks removed, lists as bullets, checklists as [ ] / [x].
 */
export function mdToPlain(md: string): string {
  return md
    .replace(/\r\n?/g, '\n')
    .split('\n')
    .map((line) => {
      let l = line.replace(/^\s{0,3}#{1,6}\s+/, '') // headings
        .replace(/^\s*>\s?/, '') // quotes
        .replace(/^(\s*)[-*+]\s+\[( |x|X)\]\s+/, (_m, sp: string, x: string) => `${sp}${x.trim() ? '[x]' : '[ ]'} `) // checklists
        .replace(/^(\s*)[-*+]\s+/, '$1• ') // bullets
        .replace(/^\s*(```|~~~).*$/, '') // code fences
        .replace(/^\s*(-{3,}|\*{3,}|_{3,})\s*$/, ''); // rules
      l = l
        .replace(/!\[([^\]]*)\]\([^)]*\)/g, '$1') // images
        .replace(/\[([^\]]+)\]\(([^)\s]+)[^)]*\)/g, (_m, text: string, url: string) => (text === url ? url : `${text} (${url})`)) // links
        .replace(/(\*\*|__)(.+?)\1/g, '$2') // bold
        .replace(/(\*|_)(?=\S)(.+?)(?<=\S)\1/g, '$2') // italic
        .replace(/~~(.+?)~~/g, '$1') // strike
        .replace(/`([^`]+)`/g, '$1') // code
        .replace(/\\([\\`*_{}[\]()#+\-.!~>|])/g, '$1'); // escapes
      return l;
    })
    .join('\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

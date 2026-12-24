import { defineConfig } from 'astro/config';

export default defineConfig({
  site: 'https://glassmacs.joshpasek.com',
  output: 'static',
  // Astro 7 drops line breaks between elements by default, which joins words
  // and flattens the R code sample. Keep the HTML whitespace rules.
  compressHTML: true,
});

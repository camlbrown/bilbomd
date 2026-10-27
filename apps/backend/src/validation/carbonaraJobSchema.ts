import * as yup from 'yup'
import {
  requiredFile,
  fileSizeTest,
  fileExtTest,
  fileNameLengthTest,
  noSpacesTest,
  noShellMetacharsTest,
  saxsCheckCarbonara,
  jsonFileCheck,
  pdbOrCifExtTest
} from './helpers/fileValidators.js'

// Phase-1 + Phase-B Carbonara job validation: structure + SAXS files plus
// coarse-grained fitting controls and optional PAE-guided flexibility.
// Numeric fields are optional here because the Mongoose schema supplies sensible
// defaults; bounds keep obviously-bad values out.
export const carbonaraJobSchema = yup.object({
  title: yup
    .string()
    .required('Job title is required')
    .max(100, 'Title too long'),
  bilbomd_mode: yup.string().oneOf(['carbonara'], 'Invalid mode').required(),
  email: yup.string().email('Invalid email address').optional(),
  dat_file: requiredFile('Experimental SAXS data is required')
    .concat(fileSizeTest(2_000_000))
    .concat(fileExtTest('dat'))
    .concat(saxsCheckCarbonara())
    .concat(noSpacesTest())
    .concat(noShellMetacharsTest())
    .concat(fileNameLengthTest()),
  // No chain-ID check (unlike other job types): Carbonara splits chains by TER
  // records, so a missing chain-ID column is valid input.
  // No generic residue allow-list check either: it flags any HETATM (e.g. Ca²⁺
  // ions or waters in a calmodulin PDB) as "unsupported" and would reject valid
  // input. The Carbonara worker sanitizes HETATM during setup, so we accept the
  // file here and let setup handle it. (Mirrors the UI carbonara schema.)
  pdb_file: requiredFile('A PDB or CIF file is required')
    .concat(pdbOrCifExtTest())
    .concat(fileSizeTest(10_000_000))
    .concat(noSpacesTest())
    .concat(noShellMetacharsTest())
    .concat(fileNameLengthTest()),
  // Optional full experimental sequence (.fasta/.fa/.txt). Advisory only —
  // used to flag residues missing from the structure; never blocks submission.
  fasta_file: yup
    .mixed()
    .test('fasta-file-optional', 'Invalid FASTA file', function (value) {
      if (value === undefined || value === null) return true
      const file = value as { size?: number; originalname?: string }
      if (!file.originalname) return true
      if (file.size !== undefined && file.size > 1_000_000) {
        return this.createError({ message: 'FASTA file must be < 1 MB' })
      }
      const name = file.originalname.toLowerCase()
      if (/\s/.test(name)) {
        return this.createError({
          message: 'FASTA file name must not contain spaces'
        })
      }
      if (name.length > 100) {
        return this.createError({ message: 'FASTA file name too long' })
      }
      if (!/\.(fasta|fa|txt)$/.test(name)) {
        return this.createError({
          message: 'FASTA file must have a .fasta, .fa or .txt extension'
        })
      }
      return true
    })
    .optional(),
  fit_n_times: yup
    .number()
    .typeError('fit_n_times must be a number')
    .integer('fit_n_times must be an integer')
    .min(1, 'fit_n_times must be at least 1')
    .max(100, 'fit_n_times too large')
    .optional(),
  // q-range bounds (Å⁻¹). Upper caps + the min_q<max_q cross-check below keep a
  // degenerate/inverted/NaN/Infinity window (which can segfault or hang the C++
  // engine) from ever reaching the runner. NaN/Infinity fail .min/.max here.
  min_q: yup
    .number()
    .typeError('min_q must be a number')
    .min(0, 'min_q must be ≥ 0')
    .max(2, 'min_q too large')
    .optional(),
  max_q: yup
    .number()
    .typeError('max_q must be a number')
    .moreThan(0, 'max_q must be > 0')
    .max(2, 'max_q too large')
    .test('max_q-gt-min_q', 'max_q must be greater than min_q', function (value) {
      const { min_q } = this.parent
      if (value == null || min_q == null) return true
      return value > min_q
    })
    .optional(),
  max_q_start: yup
    .number()
    .typeError('max_q_start must be a number')
    .moreThan(0, 'max_q_start must be > 0')
    .max(2, 'max_q_start too large')
    .test(
      'max_q_start-le-max_q',
      'max_q_start must be ≤ max_q',
      function (value) {
        const { max_q } = this.parent
        if (value == null || max_q == null) return true
        return value <= max_q
      }
    )
    .optional(),
  max_fit_steps: yup
    .number()
    .typeError('max_fit_steps must be a number')
    .integer('max_fit_steps must be an integer')
    .min(1, 'max_fit_steps must be at least 1')
    .max(100000, 'max_fit_steps too large')
    .optional(),
  mixture_n: yup
    .number()
    .typeError('mixture_n must be a number')
    .integer('mixture_n must be an integer')
    .min(1, 'mixture_n must be at least 1')
    .max(8, 'mixture_n too large')
    .optional(),
  max_mixture_combos: yup
    .number()
    .typeError('max_mixture_combos must be a number')
    .integer('max_mixture_combos must be an integer')
    .min(1, 'max_mixture_combos must be at least 1')
    .max(1000, 'max_mixture_combos too large')
    .optional(),
  rotation: yup.boolean().optional(),
  all_atom: yup.boolean().optional(),
  do_foxs: yup.boolean().optional(),
  alphafold_flex: yup.boolean().optional(),
  // Feature G (opt-in): PDBFixer missing-residue repair.
  fix_missing_residues: yup.boolean().optional(),
  fix_missing_residue_name: yup.string().optional(),
  fix_missing_residue_max_gap: yup
    .number()
    .typeError('fix_missing_residue_max_gap must be a number')
    .min(1)
    .optional(),
  // Feature D (opt-in): Guinier low-q trim.
  guinier_trim: yup.boolean().optional(),
  // Feature E(b) (opt-in): flexible disulfides.
  flexible_disulfides: yup.boolean().optional(),
  // Feature F (opt-in): split long disordered linkers (breaklink).
  split_long_linkers: yup.boolean().optional(),
  pae_flex_threshold: yup
    .number()
    .typeError('pae_flex_threshold must be a number')
    .min(0, 'pae_flex_threshold must be >= 0')
    .optional(),
  pae_file: yup.mixed().when('alphafold_flex', {
    is: true,
    then: (s) =>
      s
        .concat(requiredFile('A PAE *.json file is required when using AlphaFold flexibility'))
        .concat(jsonFileCheck())
        .concat(fileExtTest('json'))
        .concat(fileSizeTest(120_000_000))
        .concat(noSpacesTest())
        .concat(noShellMetacharsTest())
        .concat(fileNameLengthTest()),
    otherwise: (s) => s.optional()
  }),
  // Optional distance-constraints file (.dat or .txt). All constraints are
  // optional for every pathway; when absent the job runs without constraints.
  constraints_file: yup
    .mixed()
    .test(
      'constraints-file-optional',
      'Invalid constraints file',
      function (value) {
        if (value === undefined || value === null) return true
        const file = value as { size?: number; originalname?: string }
        if (!file.originalname) return true
        if (file.size !== undefined && file.size > 1_000_000) {
          return this.createError({ message: 'Constraints file must be < 1 MB' })
        }
        const name = file.originalname.toLowerCase()
        if (/\s/.test(name)) {
          return this.createError({
            message: 'Constraints file name must not contain spaces'
          })
        }
        if (name.length > 100) {
          return this.createError({ message: 'Constraints file name too long' })
        }
        if (!/\.(dat|txt)$/.test(name)) {
          return this.createError({
            message: 'Constraints file must have a .dat or .txt extension'
          })
        }
        return true
      }
    )
    .optional(),
  // B7: flex_mode selects the 3-way flexibility mode (default 'auto').
  flex_mode: yup
    .string()
    .oneOf(['auto', 'pae', 'manual'], 'flex_mode must be auto, pae, or manual')
    .optional(),
  // flex_ranges is required when flex_mode === 'manual' and must contain at
  // least one entry with a valid chain (integer >= 1) and non-empty ranges
  // where each range is [start, stop] with start <= stop (integers).
  flex_ranges: yup.mixed().when('flex_mode', {
    is: 'manual',
    then: (s) =>
      s.test(
        'flex-ranges-required-shape',
        'flex_ranges must be a non-empty array of {chain, ranges} when flex_mode is manual',
        function (value) {
          if (!value || !Array.isArray(value) || value.length === 0) {
            return this.createError({
              message:
                'flex_ranges is required and must be non-empty when flex_mode is manual'
            })
          }
          for (const entry of value as unknown[]) {
            const e = entry as { chain?: unknown; ranges?: unknown }
            if (
              typeof e.chain !== 'number' ||
              !Number.isInteger(e.chain) ||
              e.chain < 1
            ) {
              return this.createError({
                message: 'Each flex_ranges entry must have chain as integer >= 1'
              })
            }
            if (!Array.isArray(e.ranges) || e.ranges.length === 0) {
              return this.createError({
                message: 'Each flex_ranges entry must have a non-empty ranges array'
              })
            }
            for (const r of e.ranges as unknown[]) {
              const range = r as number[]
              if (
                !Array.isArray(range) ||
                range.length !== 2 ||
                !Number.isInteger(range[0]) ||
                !Number.isInteger(range[1]) ||
                range[0] > range[1]
              ) {
                return this.createError({
                  message:
                    'Each range must be [start, stop] with integer start <= stop'
                })
              }
            }
          }
          return true
        }
      ),
    otherwise: (s) => s.optional()
  }),
  // B8: multimer mode toggle (default false).
  multimer: yup.boolean().optional(),
  // chain_merges is validated WHEN multimer === true: must be an array of
  // [i, j] pairs where i, j are positive integers and i !== j.
  // Empty array is allowed (multimer on but no merges yet).
  chain_merges: yup.mixed().when('multimer', {
    is: true,
    then: (s) =>
      s.test(
        'chain-merges-shape',
        'chain_merges must be an array of [i,j] positive integer pairs with i !== j',
        function (value) {
          // undefined / null / empty array => valid (no merges yet)
          if (value === undefined || value === null) return true
          if (!Array.isArray(value)) {
            return this.createError({
              message: 'chain_merges must be an array when multimer is true'
            })
          }
          for (const pair of value as unknown[]) {
            const p = pair as number[]
            if (
              !Array.isArray(p) ||
              p.length !== 2 ||
              !Number.isInteger(p[0]) ||
              !Number.isInteger(p[1]) ||
              p[0] < 1 ||
              p[1] < 1 ||
              p[0] === p[1]
            ) {
              return this.createError({
                message:
                  'Each chain_merges entry must be [i,j] with positive integers and i !== j'
              })
            }
          }
          return true
        }
      ),
    otherwise: (s) => s.optional()
  })
})

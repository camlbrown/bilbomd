import { logger } from '../../middleware/loggers.js'
import { queueJob } from '../../queues/bilbomd.js'
import {
  BilboMdCarbonaraJob,
  IBilboMDCarbonaraJob,
  IBilboMDSteps,
  StepStatus
} from '@bilbomd/mongodb-schema'
import { Request, Response } from 'express'
import path from 'path'
import fs from 'fs-extra'
import { ValidationError } from 'yup'
import { getFileStats } from './utils/jobUtils.js'
import { config } from '../../config/config.js'
import { carbonaraJobSchema } from '../../validation/index.js'
import { DispatchUser } from '../../types/bilbomd.js'

interface ConstraintPair {
  res1: number | string
  chain1: string
  res2: number | string
  chain2: string
  distance?: number | string
}

const uploadFolder = config.uploadDir

// Coarse-grained Carbonara defaults; mirror the Mongoose schema defaults so a
// minimal phase-1 form (structure + SAXS only) still produces a valid job.
const CARBONARA_DEFAULTS = {
  fit_n_times: 4,
  min_q: 0.01,
  max_q: 0.2,
  max_q_start: 0.2,
  max_fit_steps: 1000,
  mixture_n: 1,
  max_mixture_combos: 30
}

const toNumber = (value: unknown, fallback: number): number => {
  const n = Number(value)
  return Number.isFinite(n) ? n : fallback
}

const toBoolean = (value: unknown): boolean =>
  value === true || value === 'true' || value === '1'

const handleBilboMDCarbonaraJob = async (
  req: Request,
  res: Response,
  user: DispatchUser | undefined,
  UUID: string,
  ctx: {
    accessMode: 'user' | 'anonymous'
    publicId?: string
    client_ip_hash?: string
  }
) => {
  try {
    const { bilbomd_mode: bilbomdMode, title } = req.body
    const files = req.files as { [fieldname: string]: Express.Multer.File[] }

    // Support example-data fallback (files referenced by name in the body).
    let pdbFile = files?.['pdb_file']?.[0]
    let datFile = files?.['dat_file']?.[0]
    let paeFile = files?.['pae_file']?.[0]
    const fastaFile = files?.['fasta_file']?.[0]
    const constraintsFileUpload = files?.['constraints_file']?.[0]
    if (!pdbFile && req.body.pdb_file) {
      pdbFile = {
        originalname: req.body.pdb_file,
        path: path.join(uploadFolder, UUID, req.body.pdb_file),
        size: getFileStats(path.join(uploadFolder, UUID, req.body.pdb_file)).size
      } as Express.Multer.File
    }
    if (!datFile && req.body.dat_file) {
      datFile = {
        originalname: req.body.dat_file,
        path: path.join(uploadFolder, UUID, req.body.dat_file),
        size: getFileStats(path.join(uploadFolder, UUID, req.body.dat_file)).size
      } as Express.Multer.File
    }
    if (!paeFile && req.body.pae_file) {
      paeFile = {
        originalname: req.body.pae_file,
        path: path.join(uploadFolder, UUID, req.body.pae_file),
        size: getFileStats(path.join(uploadFolder, UUID, req.body.pae_file)).size
      } as Express.Multer.File
    }

    // B8: multimer mode toggle. When false, chain_merges is ignored even if provided.
    const multimer = toBoolean(req.body.multimer)

    let chainMerges: number[][] | undefined
    if (multimer && req.body.chain_merges) {
      try {
        const parsed =
          typeof req.body.chain_merges === 'string'
            ? JSON.parse(req.body.chain_merges)
            : req.body.chain_merges
        if (Array.isArray(parsed)) {
          chainMerges = parsed as number[][]
        }
      } catch (parseErr) {
        logger.warn(`Failed to parse chain_merges: ${parseErr}`)
      }
    }

    // B7: 3-way flexibility mode. Mutually exclusive:
    //   'manual' -> store flex_ranges, force alphafold_flex=false, ignore pae_file
    //   'pae'    -> existing PAE path (alphafold_flex=true)
    //   'auto'   -> neither (default)
    const flexMode: string =
      typeof req.body.flex_mode === 'string' &&
      ['auto', 'pae', 'manual'].includes(req.body.flex_mode)
        ? req.body.flex_mode
        : 'auto'

    let flexRanges: { chain: number; ranges: number[][] }[] | undefined
    if (flexMode === 'manual' && req.body.flex_ranges) {
      try {
        const parsed =
          typeof req.body.flex_ranges === 'string'
            ? JSON.parse(req.body.flex_ranges)
            : req.body.flex_ranges
        if (Array.isArray(parsed) && parsed.length > 0) {
          flexRanges = parsed as { chain: number; ranges: number[][] }[]
        }
      } catch (parseErr) {
        logger.warn(`Failed to parse flex_ranges: ${parseErr}`)
      }
    }

    // Resolve alphafold_flex based on mode (manual overrides any form value)
    const alphafoldFlex =
      flexMode === 'pae' ? true : flexMode === 'manual' ? false : toBoolean(req.body.alphafold_flex)
    const paeFlexThreshold = toNumber(req.body.pae_flex_threshold, 16.0)

    // Resolve constraints: method (a) uploaded file, or method (b) JSON pairs.
    // For method (b) we write the pairs into carbonara_constraints.dat so the
    // worker and wrapper receive a single constraints_file path in both cases.
    const jobDir = path.join(uploadFolder, UUID)
    let constraintsFileName: string | undefined
    if (constraintsFileUpload) {
      // Method (a): uploaded file — already stored by multer with lowercased name
      constraintsFileName = constraintsFileUpload.originalname.toLowerCase()
    } else if (req.body.constraints_pairs) {
      // Method (b): JSON array of residue-pair objects serialised from the UI
      try {
        const pairs = JSON.parse(
          req.body.constraints_pairs as string
        ) as ConstraintPair[]
        if (Array.isArray(pairs) && pairs.length > 0) {
          const lines = pairs.map((p) => {
            const dist =
              p.distance !== undefined && p.distance !== ''
                ? ` ${p.distance}`
                : ''
            return `${p.res1} ${p.chain1} ${p.res2} ${p.chain2}${dist}`
          })
          const outPath = path.join(jobDir, 'carbonara_constraints.dat')
          await fs.writeFile(outPath, lines.join('\n') + '\n', 'utf8')
          constraintsFileName = 'carbonara_constraints.dat'
        }
      } catch (parseErr) {
        logger.warn(`Failed to parse constraints_pairs: ${parseErr}`)
      }
    }

    logger.info(
      `PDB File: ${pdbFile ? pdbFile.originalname.toLowerCase() : 'Not Found'}`
    )
    logger.info(
      `DAT File: ${datFile ? datFile.originalname.toLowerCase() : 'Not Found'}`
    )
    logger.info(
      `PAE File: ${paeFile ? paeFile.originalname.toLowerCase() : 'Not provided'}`
    )

    const jobPayload = {
      title,
      bilbomd_mode: bilbomdMode,
      email: req.body.email,
      dat_file: datFile,
      pdb_file: pdbFile,
      fasta_file: fastaFile,
      pae_file: paeFile,
      constraints_file: constraintsFileUpload,
      fit_n_times: req.body.fit_n_times,
      min_q: req.body.min_q,
      max_q: req.body.max_q,
      max_q_start: req.body.max_q_start,
      max_fit_steps: req.body.max_fit_steps,
      mixture_n: req.body.mixture_n,
      max_mixture_combos: req.body.max_mixture_combos,
      rotation: req.body.rotation,
      all_atom: req.body.all_atom,
      do_foxs: req.body.do_foxs,
      alphafold_flex: alphafoldFlex,
      pae_flex_threshold: paeFlexThreshold,
      flex_mode: flexMode,
      flex_ranges: flexRanges,
      multimer,
      chain_merges: chainMerges
    }

    try {
      await carbonaraJobSchema.validate(jobPayload, { abortEarly: false })
    } catch (validationErr) {
      if (validationErr instanceof ValidationError) {
        logger.warn('Carbonara job payload validation failed', validationErr)
        return res.status(400).json({
          message: 'Validation failed',
          errors: validationErr.inner?.map((err) => ({
            path: err.path,
            message: err.message
          }))
        })
      }
      throw validationErr
    }

    const steps: IBilboMDSteps = {
      results: { status: StepStatus.Waiting, message: '' },
      ...(ctx.accessMode === 'user' && {
        email: { status: StepStatus.Waiting, message: '' }
      })
    }

    // Multi-structure mixture: additional uploaded structures (species 2..n).
    const mixturePdbFiles = (files?.['mixture_pdb_files'] ?? []).map((f) =>
      f.originalname.toLowerCase()
    )

    const jobData = {
      title,
      uuid: UUID,
      pdb_file: pdbFile.originalname.toLowerCase(),
      fasta_file: fastaFile
        ? fastaFile.originalname.toLowerCase()
        : undefined,
      mixture_pdb_files:
        mixturePdbFiles.length > 0 ? mixturePdbFiles : undefined,
      data_file: datFile.originalname.toLowerCase(),
      // manual mode: ignore PAE file even if uploaded
      pae_file:
        flexMode === 'manual'
          ? undefined
          : paeFile
            ? paeFile.originalname.toLowerCase()
            : undefined,
      constraints_file: constraintsFileName,
      fit_n_times: toNumber(req.body.fit_n_times, CARBONARA_DEFAULTS.fit_n_times),
      min_q: toNumber(req.body.min_q, CARBONARA_DEFAULTS.min_q),
      max_q: toNumber(req.body.max_q, CARBONARA_DEFAULTS.max_q),
      max_q_start: toNumber(req.body.max_q_start, CARBONARA_DEFAULTS.max_q_start),
      max_fit_steps: toNumber(
        req.body.max_fit_steps,
        CARBONARA_DEFAULTS.max_fit_steps
      ),
      mixture_n: toNumber(req.body.mixture_n, CARBONARA_DEFAULTS.mixture_n),
      max_mixture_combos: toNumber(
        req.body.max_mixture_combos,
        CARBONARA_DEFAULTS.max_mixture_combos
      ),
      rotation: toBoolean(req.body.rotation),
      all_atom: toBoolean(req.body.all_atom),
      do_foxs: req.body.do_foxs !== undefined ? toBoolean(req.body.do_foxs) : true,
      alphafold_flex: alphafoldFlex,
      pae_flex_threshold: paeFlexThreshold,
      flex_mode: flexMode,
      flex_ranges: flexMode === 'manual' ? flexRanges : undefined,
      multimer,
      chain_merges: multimer ? chainMerges : undefined,
      // Feature G (opt-in): PDBFixer missing-residue repair. Store name/max_gap
      // only when the user set the toggle (advanced tuners default in the wrapper).
      fix_missing_residues: toBoolean(req.body.fix_missing_residues),
      fix_missing_residue_name: toBoolean(req.body.fix_missing_residues)
        ? req.body.fix_missing_residue_name || undefined
        : undefined,
      fix_missing_residue_max_gap:
        toBoolean(req.body.fix_missing_residues) &&
        req.body.fix_missing_residue_max_gap !== undefined
          ? toNumber(req.body.fix_missing_residue_max_gap, 80)
          : undefined,
      // Feature D (opt-in): Guinier low-q trim of the SAXS.
      guinier_trim: toBoolean(req.body.guinier_trim),
      // Feature E(b) (opt-in): flexible disulfides (hold S-S as constraints).
      flexible_disulfides: toBoolean(req.body.flexible_disulfides),
      // Feature F (opt-in): split long disordered linkers (breaklink).
      split_long_linkers: toBoolean(req.body.split_long_linkers),
      status: 'Submitted',
      time_submitted: new Date(),
      steps,
      access_mode: ctx.accessMode,
      ...(user ? { user } : {}),
      ...(ctx.accessMode === 'anonymous' && ctx.publicId
        ? { public_id: ctx.publicId }
        : {}),
      ...(ctx.accessMode === 'anonymous' && ctx.publicId
        ? { client_ip_hash: ctx.client_ip_hash }
        : {})
    }

    const newJob: IBilboMDCarbonaraJob = new BilboMdCarbonaraJob(jobData)
    await newJob.save()
    logger.info(`${bilbomdMode} Job saved to MongoDB: ${newJob._id.toString()}`)

    // Enqueue on the shared bilbomd queue; the worker routes 'carbonara' to the
    // Carbonara pipeline via bilboMdHandler.
    const jobDataForQueue = {
      type: bilbomdMode,
      title: newJob.title,
      uuid: newJob.uuid,
      jobid: newJob._id.toString()
    }
    const BullId = await queueJob(jobDataForQueue)

    logger.info(`${bilbomdMode} Job assigned UUID: ${newJob.uuid}`)
    logger.info(`${bilbomdMode} Job assigned BullMQ ID: ${BullId}`)

    if (ctx.accessMode === 'anonymous') {
      const origin = req.get('origin')
      const baseUrl =
        process.env.PUBLIC_BASE_URL ||
        origin ||
        `${req.protocol}://${req.get('host')}`
      const resultPath = `/results/${ctx.publicId}`
      const resultUrl = `${baseUrl}${resultPath}`

      res.status(200).json({
        message: `New BilboMD Carbonara Job successfully created`,
        jobid: newJob._id.toString(),
        uuid: newJob.uuid,
        publicId: ctx.publicId,
        resultUrl,
        resultPath
      })
    } else {
      res.status(200).json({
        message: `New BilboMD Carbonara Job successfully created`,
        jobid: newJob._id.toString(),
        uuid: newJob.uuid
      })
    }
  } catch (error) {
    if (error instanceof Error) {
      logger.error(`Error in handleBilboMDCarbonaraJob: ${error.message}`)
      logger.error(`Stack Trace: ${error.stack}`)
    } else {
      logger.error(`Non-standard error object: ${error}`)
    }
    res
      .status(500)
      .json({ message: 'Failed to create handleBilboMDCarbonaraJob job' })
  }
}

export { handleBilboMDCarbonaraJob }

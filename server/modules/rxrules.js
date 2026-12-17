// Curated clinical rules that a free-text `drugs.interacts` column cannot give you:
// a real pair table, adult dose ceilings, renal limits and pregnancy flags.
// Deliberately dependency-free and offline.

// ---- drug-drug pairs -------------------------------------------------------
// [A, B, severity, advice]. Matched on generic OR brand OR class text, so a
// receptionist's typo-free drug name still matches ("Ecosprin" -> aspirin).
const PAIRS = [
  ['warfarin', 'aspirin', 'critical', 'Bleeding risk: avoid together unless cardiology insists; if combined, keep INR checked.'],
  ['warfarin', 'ibuprofen', 'critical', 'NSAID + warfarin: GI bleed risk. Use paracetamol instead.'],
  ['warfarin', 'diclofenac', 'critical', 'NSAID + warfarin: GI bleed risk.'],
  ['warfarin', 'ciprofloxacin', 'high', 'Ciprofloxacin raises INR. Reduce warfarin, recheck INR in 3 days.'],
  ['warfarin', 'metronidazole', 'high', 'Metronidazole raises INR sharply.'],
  ['warfarin', 'fluconazole', 'high', 'Fluconazole raises INR.'],
  ['warfarin', 'cotrimoxazole', 'high', 'Co-trimoxazole raises INR and bleeding risk.'],
  ['aspirin', 'clopidogrel', 'high', 'Dual antiplatelet: only for a defined stent/stroke plan, not routine.'],
  ['aspirin', 'ibuprofen', 'high', 'Ibuprofen blocks aspirin cardioprotection and irritates the stomach.'],
  ['ace', 'potassium', 'high', 'ACE inhibitor + potassium: hyperkalaemia risk. Check K+ within a week.'],
  ['ramipril', 'spironolactone', 'high', 'Hyperkalaemia risk, especially with kidney disease.'],
  ['enalapril', 'spironolactone', 'high', 'Hyperkalaemia risk.'],
  ['telmisartan', 'spironolactone', 'high', 'Hyperkalaemia risk.'],
  ['metformin', 'contrast', 'high', 'Stop metformin before iodinated contrast, restart after 48 h with normal creatinine.'],
  ['metformin', 'alcohol', 'medium', 'Alcohol with metformin: lactic acidosis risk.'],
  ['metformin', 'ckd', 'high', 'Metformin is unsafe below eGFR 30 and needs a reduced dose at 30-45.'],
  ['nsaid', 'ace', 'high', 'NSAID + ACE inhibitor: kidney injury risk, "triple whammy" if a diuretic is also on board.'],
  ['nsaid', 'diuretic', 'high', 'NSAID blunts the diuretic and hurts the kidney.'],
  ['nsaid', 'ckd', 'critical', 'Avoid NSAIDs in kidney disease. Use paracetamol.'],
  ['ibuprofen', 'telmisartan', 'high', 'Kidney injury risk in a dehydrated patient.'],
  ['diclofenac', 'telmisartan', 'high', 'Kidney injury risk.'],
  ['ciprofloxacin', 'tizanidine', 'critical', 'Ciprofloxacin raises tizanidine levels: severe hypotension and sedation. Contraindicated.'],
  ['ciprofloxacin', 'antacid', 'medium', 'Antacids block ciprofloxacin absorption: give 2 h apart.'],
  ['levofloxacin', 'antacid', 'medium', 'Give the antacid 2 h after levofloxacin.'],
  ['doxycycline', 'antacid', 'medium', 'Antacids and iron block doxycycline: separate by 2 h.'],
  ['doxycycline', 'calcium', 'medium', 'Calcium/iron block doxycycline absorption.'],
  ['azithromycin', 'ondansetron', 'high', 'Both prolong QT. Avoid in cardiac patients.'],
  ['ondansetron', 'amiodarone', 'critical', 'QT prolongation: arrhythmia risk.'],
  ['ondansetron', 'haloperidol', 'high', 'QT prolongation risk.'],
  ['tramadol', 'sertraline', 'high', 'Serotonin syndrome risk.'],
  ['tramadol', 'fluoxetine', 'high', 'Serotonin syndrome risk.'],
  ['tramadol', 'amitriptyline', 'high', 'Seizure threshold falls; serotonin risk.'],
  ['amitriptyline', 'ondansetron', 'high', 'QT prolongation risk.'],
  ['sertraline', 'mao', 'critical', 'MAO inhibitor within 14 days: serotonin syndrome. Contraindicated.'],
  ['metoprolol', 'verapamil', 'critical', 'Bradycardia and heart block: avoid IV verapamil with a beta blocker.'],
  ['atenolol', 'verapamil', 'high', 'Bradycardia and heart block risk.'],
  ['digoxin', 'furosemide', 'high', 'Hypokalaemia from furosemide increases digoxin toxicity.'],
  ['digoxin', 'amiodarone', 'critical', 'Amiodarone doubles digoxin level: halve the dose.'],
  ['glimepiride', 'insulin', 'high', 'Two glucose-lowering agents: hypoglycaemia risk, counsel the patient.'],
  ['glimepiride', 'alcohol', 'medium', 'Alcohol with a sulfonylurea: hypoglycaemia.'],
  ['isoniazid', 'rifampicin', 'medium', 'Expected in ATT; watch liver enzymes.'],
  ['isoniazid', 'pyrazinamide', 'medium', 'ATT combination: monitor LFTs.'],
  ['methotrexate', 'nsaid', 'critical', 'NSAIDs reduce methotrexate clearance: marrow toxicity.'],
  ['methotrexate', 'cotrimoxazole', 'critical', 'Additive folate blockade: severe marrow suppression.'],
  ['levothyroxine', 'calcium', 'medium', 'Calcium and iron block thyroxine: give 4 h apart.'],
  ['levothyroxine', 'omeprazole', 'medium', 'PPIs reduce thyroxine absorption: recheck TSH.'],
  ['iron', 'calcium', 'medium', 'Give iron and calcium at different times.'],
  ['amoxicillin', 'warfarin', 'medium', 'Antibiotics can raise INR; recheck if on warfarin.'],
  ['clopidogrel', 'omeprazole', 'medium', 'Omeprazole reduces clopidogrel activation; prefer pantoprazole.'],
  ['phenytoin', 'cotrimoxazole', 'high', 'Phenytoin level rises: watch for toxicity.'],
  ['carbamazepine', 'erythromycin', 'high', 'Erythromycin raises carbamazepine to toxic levels.'],
  ['sildenafil', 'nitrate', 'critical', 'Nitrate + sildenafil: fatal hypotension. Contraindicated.'],
  ['sildenafil', 'tamsulosin', 'medium', 'Postural hypotension: start low.'],
  ['ramipril', 'nsaid', 'high', 'Kidney function and blood pressure control both suffer.'],
  ['spironolactone', 'potassium', 'critical', 'Added potassium with spironolactone: hyperkalaemia.'],
  ['fluconazole', 'atorvastatin', 'high', 'Muscle toxicity risk: pause the statin for the course.'],
  ['claritromycin', 'atorvastatin', 'high', 'Muscle toxicity risk.'],
  ['claritromycin', 'simvastatin', 'critical', 'Simvastatin with clarithromycin: rhabdomyolysis. Stop the statin.'],
  ['oral contraceptive', 'rifampicin', 'high', 'Rifampicin cancels the pill: use a barrier method.'],
  ['oral contraceptive', 'phenytoin', 'high', 'Enzyme inducers reduce contraceptive cover.'],
  ['hydroxychloroquine', 'azithromycin', 'high', 'QT prolongation.'],
  ['hydroxychloroquine', 'ondansetron', 'high', 'QT prolongation.'],
  ['prednisolone', 'nsaid', 'high', 'GI ulcer risk: add a PPI.'],
  ['prednisolone', 'ibuprofen', 'high', 'GI ulcer risk: add a PPI.'],
  ['dexamethasone', 'nsaid', 'medium', 'GI ulcer risk.'],
  ['ceftriaxone', 'calcium', 'critical', 'Ceftriaxone with IV calcium: precipitate. Never mix in the same line.'],
  ['ceftriaxone', 'ringer', 'critical', 'Ceftriaxone in Ringer lactate: precipitation. Use saline.'],
];

// Class words that should match any member of the family.
const FAMILY = [
  [/^(ace|acei|ace inhibitor|ramipril|enalapril|lisinopril|perindopril)/, 'ace'],
  [/^(nsaid|ibuprofen|diclofenac|aceclofenac|naproxen|ketorolac|mefenamic|indomethacin|etoricoxib|nimesulide)/, 'nsaid'],
  [/^(antacid|pantoprazole|omeprazole|rabeprazole|esomeprazole|sucralfate|aluminium|magnesium|gelusil|digene)/, 'antacid'],
  [/^(potassium|kcl|k citrate|potassium chloride)/, 'potassium'],
  [/^(diuretic|furosemide|torsemide|hydrochlorothiazide|hctz|chlorthalidone)/, 'diuretic'],
  [/^(nitrate|nitroglycerin|isosorbide|sorbitrate|ntg)/, 'nitrate'],
  [/^(mao|maoi|selegiline|tranylcypromine|phenelzine)/, 'mao'],
  [/^(contrast|iohexol|iopamidol|iodixanol|omnipaque)/, 'contrast'],
  [/^(oral contraceptive|ocp|combined pill|ethinylestradiol|levonorgestrel)/, 'oral contraceptive'],
  [/^(iron|ferrous|ferric|orofer|autrin)/, 'iron'],
  [/^(calcium|calcimax|shelcal|ostocalcium)/, 'calcium'],
  [/^(ckd|chronic kidney disease|renal failure)/, 'ckd'],
];

function familyOf(text) {
  const t = String(text || '').toLowerCase();
  const hit = FAMILY.find(([re]) => re.test(t));
  return hit ? hit[1] : null;
}

function hayOf(drug) {
  const raw = [drug.name, drug.generic, drug.drug_class].filter(Boolean).join(' ').toLowerCase();
  return { raw, fam: familyOf(raw) };
}

function matches(token, drug) {
  const { raw, fam } = hayOf(drug);
  if (fam === token) return true;
  if (raw.includes(token)) return true;
  // "aspirin" must match "Ecosprin" style brands only through the generic column,
  // never by accident, so we do not fuzzy-match short tokens.
  return token.length >= 6 && raw.split(/[^a-z]+/).some((w) => w.startsWith(token.slice(0, 6)));
}

// ---- adult ceilings, renal and pregnancy flags ------------------------------
const MAX_DOSE = [
  [/paracetamol|acetaminophen|dolo|calpol|crocin/, 1000, 'mg per dose', 4000, 'mg per day'],
  [/ibuprofen|brufen/, 800, 'mg per dose', 2400, 'mg per day'],
  [/diclofenac|voveran/, 75, 'mg per dose', 150, 'mg per day'],
  [/aceclofenac|zerodol/, 100, 'mg per dose', 200, 'mg per day'],
  [/naproxen/, 500, 'mg per dose', 1000, 'mg per day'],
  [/tramadol/, 100, 'mg per dose', 400, 'mg per day'],
  [/amoxicillin|mox/, 1000, 'mg per dose', 3000, 'mg per day'],
  [/azithromycin|azee|azithral/, 500, 'mg per day', 500, 'mg per day'],
  [/metformin|glycomet/, 1000, 'mg per dose', 3000, 'mg per day'],
  [/glimepiride|amaryl/, 8, 'mg per day', 8, 'mg per day'],
  [/amlodipine|amlong/, 10, 'mg per day', 10, 'mg per day'],
  [/telmisartan|telma/, 80, 'mg per day', 80, 'mg per day'],
  [/atorvastatin|atorva/, 80, 'mg per day', 80, 'mg per day'],
  [/cetirizine|okacet|alerid/, 10, 'mg per day', 10, 'mg per day'],
  [/montelukast|montair/, 10, 'mg per day', 10, 'mg per day'],
  [/ondansetron|emeset|vomikind/, 8, 'mg per dose', 24, 'mg per day'],
  [/prednisolone|omnacortil|wysolone/, 60, 'mg per day', 60, 'mg per day'],
  [/levothyroxine|thyronorm|eltroxin/, 200, 'mcg per day', 200, 'mcg per day'],
  [/sertraline|daxid|serlift/, 200, 'mg per day', 200, 'mg per day'],
  [/amitriptyline|tryptomer/, 150, 'mg per day', 150, 'mg per day'],
  [/doxycycline|doxy/, 100, 'mg per dose', 200, 'mg per day'],
  [/ciprofloxacin|ciplox|cifran/, 750, 'mg per dose', 1500, 'mg per day'],
  [/levofloxacin|levoflox|levocet/, 750, 'mg per day', 750, 'mg per day'],
  [/cefixime|taxim-o|zifi/, 400, 'mg per day', 400, 'mg per day'],
  [/ceftriaxone|monocef/, 2000, 'mg per dose', 4000, 'mg per day'],
  [/salbutamol|asthalin|ventorlin/, 4, 'mg per dose', 16, 'mg per day'],
  [/codeine/, 60, 'mg per dose', 240, 'mg per day'],
  [/dextromethorphan/, 30, 'mg per dose', 120, 'mg per day'],
];

// Drugs to avoid or reduce when the kidneys are weak (eGFR bands in mL/min).
const RENAL = [
  [/metformin|glycomet/, 30, 'Stop below eGFR 30; halve the dose at 30-45.'],
  [/nsaid|ibuprofen|diclofenac|aceclofenac|naproxen|ketorolac|nimesulide/, 60, 'Avoid NSAIDs below eGFR 60.'],
  [/nitrofurantoin/, 30, 'Avoid below eGFR 30: ineffective and toxic.'],
  [/spironolactone/, 30, 'Avoid below eGFR 30: hyperkalaemia.'],
  [/enoxaparin|clexane/, 30, 'Halve the dose below eGFR 30.'],
  [/gabapentin|pregabalin/, 60, 'Reduce the dose below eGFR 60.'],
  [/colchicine/, 30, 'Reduce the dose; toxicity rises fast.'],
  [/ranitidine|famotidine/, 50, 'Halve the dose below eGFR 50.'],
  [/cotrimoxazole|septran/, 30, 'Avoid below eGFR 30.'],
  [/acyclovir|valacyclovir/, 25, 'Reduce the dose; hydrate well.'],
];

// Pregnancy: X = never, D = only if life-saving.
const PREGNANCY = [
  [/isotretinoin|accutane|sotret/, 'X', 'Severe fetal malformation: never in pregnancy.'],
  [/warfarin/, 'X', 'Fetal bleeding and malformation: use heparin instead.'],
  [/methotrexate/, 'X', 'Abortifacient and teratogenic.'],
  [/atorvastatin|rosuvastatin|simvastatin/, 'X', 'Stop statins in pregnancy.'],
  [/ramipril|enalapril|lisinopril|telmisartan|losartan|olmesartan/, 'X', 'ACE/ARB harm the fetal kidney: switch to labetalol or nifedipine.'],
  [/doxycycline|tetracycline/, 'D', 'Stains teeth and affects fetal bone after 15 weeks.'],
  [/ciprofloxacin|levofloxacin|ofloxacin/, 'D', 'Avoid unless no alternative.'],
  [/ibuprofen|diclofenac|aceclofenac|naproxen|ketorolac/, 'D', 'Avoid in the third trimester: closes the ductus.'],
  [/cotrimoxazole|septran/, 'D', 'Avoid in the first trimester and near term.'],
  [/phenytoin|carbamazepine|valproate|sodium valproate/, 'X', 'Neural tube defects: needs a specialist plan.'],
  [/fluconazole/, 'D', 'High dose is teratogenic.'],
  [/ondansetron/, 'D', 'Use only if vomiting is unmanageable.'],
];

// Paediatric: never give to a child under this age.
const CHILD_AVOID = [
  [/aspirin|ecosprin/, 16, 'Aspirin under 16: Reye syndrome risk.'],
  [/ciprofloxacin|levofloxacin|ofloxacin/, 18, 'Fluoroquinolones are avoided in children.'],
  [/doxycycline|tetracycline/, 8, 'Stains permanent teeth under 8.'],
  [/codeine/, 12, 'Codeine under 12: breathing depression.'],
  [/tramadol/, 12, 'Tramadol under 12 is not recommended.'],
  [/promethazine/, 2, 'Not under 2 years.'],
  [/loperamide|imodium/, 2, 'Not under 2 years.'],
];

function findRule(list, drug) {
  const { raw } = hayOf(drug);
  return list.find((r) => r[0].test(raw)) || null;
}

function checkRx(drugRows, patient = {}, opts = {}) {
  const alerts = [];
  const rows = (drugRows || []).filter(Boolean);

  // 1. curated pairs
  for (let i = 0; i < rows.length; i++) {
    for (let j = i + 1; j < rows.length; j++) {
      const A = rows[i], B = rows[j];
      for (const [ta, tb, sev, advice] of PAIRS) {
        const hit = (matches(ta, A) && matches(tb, B)) || (matches(tb, A) && matches(ta, B));
        if (hit) {
          alerts.push({
            severity: sev, type: 'interaction', rule: `${ta}+${tb}`,
            message: `${A.name} + ${B.name}: ${advice}`,
          });
          break;
        }
      }
    }
  }

  // 2. dose ceilings
  const doses = opts.doses || {};
  rows.forEach((d) => {
    const rule = findRule(MAX_DOSE, d);
    if (!rule) return;
    const given = Number(doses[d.id] ?? doses[String(d.id)] ?? 0);
    if (!given) return;
    const [, perDose, perDoseUnit, perDay, perDayUnit] = rule;
    if (given > perDay) {
      alerts.push({ severity: 'high', type: 'dose', rule: 'max-day', message: `${d.name}: ${given} ${perDayUnit.split(' ')[0]} is above the adult ceiling of ${perDay} ${perDayUnit}.` });
    } else if (given > perDose && perDose < perDay) {
      alerts.push({ severity: 'medium', type: 'dose', rule: 'max-dose', message: `${d.name}: ${given} exceeds the usual single dose of ${perDose} ${perDoseUnit}.` });
    }
  });

  // 3. kidney
  const egfr = Number(opts.egfr || 0);
  if (egfr > 0) {
    rows.forEach((d) => {
      const rule = findRule(RENAL, d);
      if (rule && egfr < rule[1]) {
        alerts.push({ severity: 'high', type: 'renal', rule: 'egfr', message: `${d.name}: eGFR ${egfr}. ${rule[2]}` });
      }
    });
  }

  // 4. pregnancy
  if (opts.pregnant || String(patient.pregnancy || '').toLowerCase() === 'yes' || Number(patient.is_pregnant) === 1) {
    rows.forEach((d) => {
      const rule = findRule(PREGNANCY, d);
      if (rule) {
        alerts.push({ severity: rule[1] === 'X' ? 'critical' : 'high', type: 'pregnancy', rule: 'preg-' + rule[1], message: `${d.name} (category ${rule[1]}): ${rule[2]}` });
      }
    });
  }

  // 5. age
  const age = Number(opts.age ?? patient.age ?? 0);
  if (age > 0) {
    rows.forEach((d) => {
      const rule = findRule(CHILD_AVOID, d);
      if (rule && age < rule[1]) {
        alerts.push({ severity: 'critical', type: 'paediatric', rule: 'age', message: `${d.name}: ${rule[2]} (patient is ${age}).` });
      }
    });
  }

  return alerts;
}

module.exports = { checkRx, PAIRS, MAX_DOSE, RENAL, PREGNANCY, CHILD_AVOID, familyOf };

// CKD-EPI 2021 (no race term). Creatinine in mg/dL.
function egfrFrom(creatinine, age, gender) {
  const scr = Number(creatinine);
  const a = Number(age);
  if (!scr || !a) return 0;
  const female = /^f/i.test(String(gender || ''));
  const k = female ? 0.7 : 0.9;
  const al = female ? -0.241 : -0.302;
  const min = Math.min(scr / k, 1) ** al;
  const max = Math.max(scr / k, 1) ** -1.2;
  return Math.round(142 * min * max * (0.9938 ** a) * (female ? 1.012 : 1));
}
module.exports.egfrFrom = egfrFrom;

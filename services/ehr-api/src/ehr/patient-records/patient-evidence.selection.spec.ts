import {evidence} from './patient-evidence.types';
import {selectEvidence,decimalDifference,labComparisons,temporalOrder,withTemporalEvidence} from './patient-evidence.selection';
const record=(kind:'note'|'prescription'|'import'|'lab_result',id:string,date:string,fields:Record<string,unknown>)=>evidence({kind,id,version:'1',title:'Synthetic '+id,recordedAt:date,effectiveAt:date,provenance:'Synthetic',quality:'recorded',fields});
it('finds the latest prescription outside the former top-five note search and retains patient-reported medicine provenance',()=>{
 const older=record('prescription','old','2020-01-01',{medication:'Old medicine'}),latest=record('prescription','latest','2026-10-13',{medication:'Latest medicine'});
 const reported=record('import','reported','2024-01-01',{infoType:'medication',record:'Patient says paracetamol'});
 const selected=selectEvidence([older,...Array.from({length:55},(_,i)=>record('note',String(i),'2025-01-01',{text:'Unrelated'})),reported,latest],'medications','all medicines');
 expect(selected.sources[0]!.id).toBe('latest');expect(selected.sources.map(s=>s.id)).toEqual(expect.arrayContaining(['reported','old']));
 expect(selected.partial).toBe(false);expect(selected.sources.find(s=>s.id==='reported')!.kind).toBe('import');
});
it('orders condition mentions by recorded date and does not infer actual disease onset',()=>{
 const sources=selectEvidence([record('note','new','2026-01-01',{text:'Diabetes review'}),record('import','old','2020-01-01',{record:'Diabetes reported'}),record('note','other','2010-01-01',{text:'Unrelated'})],'condition','diabetes').sources;
 expect(sources.map(s=>s.id)).toEqual(['old','new']);
});
it('uses exact numeric changes without crossing analytes, specimens, missing units or mismatched units',()=>{
 const fields={codeSystem:'loinc',code:'synthetic-analyte',specimen:'blood',unit:'mg/dL'};
 const sources=[record('lab_result','a','2026-01-01',{...fields,numericValue:'120.10'}),record('lab_result','b','2026-02-01',{...fields,numericValue:'100.05'}),record('lab_result','c','2026-03-01',{...fields,unit:'mmol/L',numericValue:'5.1'}),record('lab_result','d','2026-04-01',{...fields,specimen:'urine',numericValue:'42'})];
 expect(labComparisons(sources)).toEqual([{previousReference:1,currentReference:2,change:'-20.05',unit:'mg/dL'}]);
 expect(decimalDifference('0.3','0.1')).toBe('0.2');expect(decimalDifference('x','1')).toBeNull();
});
it('chunks/truncates long histories with an explicit partial-coverage flag rather than asserting a complete answer',()=>{
 const selected=selectEvidence([record('note','long','2026-01-01',{text:'x'.repeat(80000)})],'summary','history');
 expect(selected.sources).toHaveLength(1);expect(selected.partial).toBe(true);expect(selected.sources[0]!.content).toContain('truncated');
});
it('selects a record the patient added as a medicine for medicine questions, and a test or a scan or X-ray for result questions',()=>{
 const entry=(id:string,type:string)=>evidence({kind:'patient_entry',id,version:'1',title:'Synthetic '+id,recordedAt:'2026-10-01',
  effectiveAt:'2026-10-01T00:00:00.000Z',provenance:'Record added by the patient, not checked by a health worker',quality:'patient reported',
  fields:{type,place:null,date:'2026-10-01',notes:null}});
 const records=[entry('medicine','medicine'),entry('test','test'),entry('imaging','imaging'),entry('visit','visit')];
 expect(selectEvidence(records,'medications','my medicines').sources.map(s=>s.id)).toEqual(['medicine']);
 expect(selectEvidence(records,'labs','my results').sources.map(s=>s.id)).toEqual(['test','imaging']);
 expect(selectEvidence(records,'summary','history').sources).toHaveLength(4);
 expect(records.every(r=>r.origin==='patient')).toBe(true);
});
describe('records the patient added beside the others (0185)',()=>{
 const added=(id:string,type:string,date:string,recordedAt='2026-12-20T09:00:00.000Z',notes:string|null=null)=>evidence({kind:'patient_entry',id,version:'1',
  title:'Synthetic '+id,recordedAt,effectiveAt:`${date}T00:00:00.000Z`,provenance:'Record added by the patient, not checked by a health worker',
  quality:'patient reported',fields:{type,place:null,date,notes}});
 const condition=evidence({kind:'diagnosis',id:'dx',version:'1',title:'Synthetic asthma',recordedAt:'2026-03-01',effectiveAt:'2026-03-01',
  provenance:'Clinician recorded condition',quality:'confirmed',fields:{condition:'Synthetic asthma'}});
 const active=record('prescription','rx','2026-03-01',{medication:'Synthetic inhaler',status:'active'});
 it.each([58,59,60,200])('keeps every other record of a summary when the patient added %i newer ones, still newest first',count=>{
  const own=Array.from({length:count},(_,i)=>added(`own${i}`,'visit','2026-06-01'));
  const selection=selectEvidence([...own,condition,active],'summary','summary');
  const ids=selection.sources.map(s=>s.id);
  expect(ids.slice(-2).sort()).toEqual(['dx','rx']);
  expect(ids).toHaveLength(Math.min(60,count+2));
  expect(selection.partial).toBe(count>58);
 });
 it('never cuts another record for one the patient added: the others are the ones selected without them',()=>{
  const others=[...Array.from({length:20},(_,i)=>record('note',`n${i}`,`2020-01-${String(i+1).padStart(2,'0')}`,{text:'x'.repeat(5000)})),condition,active];
  const own=Array.from({length:100},(_,i)=>added(`own${i}`,'medicine','2026-06-01','2026-12-20T09:00:00.000Z','y'.repeat(1000)));
  for(const intent of ['summary','medications','search'] as const) {
   const without=selectEvidence(others,intent,'').sources.map(s=>s.id);
   expect(selectEvidence([...own,...others],intent,'').sources.filter(s=>s.kind!=='patient_entry').map(s=>s.id)).toEqual(without);
  }
 });
 // A photo or file on such a record (0187), dated as its record and uploaded later.
 const file=(id:string,date:string,text='Page 1: Synthetic result',recordedAt='2026-12-20T09:00:00.000Z')=>evidence({kind:'patient_entry_document',id,version:'1',
  title:'File you added',recordedAt,effectiveAt:`${date}T00:00:00.000Z`,provenance:'Patient provided file; machine extracted, not clinician verified',
  quality:'machine extracted, unverified',fields:{text}});
 it('never cuts another record for a file the patient added either, and reads the files for results and medicines',()=>{
  const others=[...Array.from({length:12},(_,i)=>evidence({kind:'document',id:`d${i}`,version:'1',title:'Clinical document',recordedAt:`2020-01-${String(i+1).padStart(2,'0')}`,
   effectiveAt:null,provenance:'Synthetic',quality:'recorded',fields:{text:'x'.repeat(5000)}})),condition,active];
  const own=Array.from({length:100},(_,i)=>file(`own${i}`,'2026-06-01','y'.repeat(4000)));
  for(const intent of ['summary','medications','labs','search'] as const) {
   const without=selectEvidence(others,intent,'').sources.map(s=>s.id);
   const selection=selectEvidence([...own,...others],intent,'');
   expect(selection.sources.filter(s=>s.kind!=='patient_entry_document').map(s=>s.id)).toEqual(without);
   expect(selection.sources.some(s=>s.kind==='patient_entry_document')).toBe(true);
   expect(selection.partial).toBe(true);
  }
 });
 it('dates a file by its record: an old result uploaded today is not the latest one, and never takes another record\'s place in a dated question',()=>{
  const result=record('lab_result','lab','2026-03-01',{test:'Synthetic test',numericValue:'1'});
  const latest=withTemporalEvidence([file('old-scan','1998-05-01'),result],[],'what is my latest test',false);
  expect(latest.sources.map(s=>s.id)).toEqual(['lab','old-scan']);
  const own=[...Array.from({length:8},(_,i)=>file(`old${i}`,`2001-06-0${i+1}`)),...Array.from({length:8},(_,i)=>file(`new${i}`,`2026-06-0${i+1}`))];
  expect(withTemporalEvidence([...own,result],[],'what is my latest test',false).sources.map(s=>s.id).slice(0,7))
   .toEqual(['new7','new6','new5','new4','new3','new2','lab']);
 });
 it('orders a medicine the patient added by the date they gave, not by the day they typed it',()=>{
  const own=Array.from({length:60},(_,i)=>added(`own${i}`,'medicine','1995-06-01'));
  const recent=added('recent','medicine','2026-05-01','2026-12-01T09:00:00.000Z');
  const selection=selectEvidence([...own,active,recent],'medications','what medicines is she on');
  expect(selection.sources.map(s=>s.id).slice(0,3)).toEqual(['recent','rx','own0']);
  expect(selection.partial).toBe(true);
 });
 it.each([['when was my first visit','visit'],['what was my first diagnosis','diagnosis'],['when was my first scan','imaging'],
  ['what was my first medicine','medicine']])('reads dates before 1970 for %j',(question,type)=>{
  const records=['1971-04-05','1962-04-05','1970-01-01','1969-12-31'].map(date=>added(date,type,date));
  const result=withTemporalEvidence(records,[],question,false);
  expect(result.sources.map(s=>s.id)).toEqual(['1962-04-05','1969-12-31','1970-01-01','1971-04-05']);
  expect(selectEvidence(records,'summary','summary').sources.map(s=>s.id)).toEqual(['1971-04-05','1970-01-01','1969-12-31','1962-04-05']);
 });
 it('puts a record without a date last, whatever the order asked for and however old the others are',()=>{
  const undated=evidence({kind:'attachment',id:'undated',version:'1',title:'Imported attachment',recordedAt:null,effectiveAt:null,
   provenance:'Scanned',quality:'recorded',fields:{text:'Synthetic result'}});
  const old=added('old','test','1962-04-05'),later=added('later','test','2020-04-05');
  expect(withTemporalEvidence([undated,later,old],[undated],'my first test',false).sources.map(s=>s.id)).toEqual(['old','later','undated']);
  expect(withTemporalEvidence([undated,later,old],[undated],'my latest test',false).sources.map(s=>s.id)).toEqual(['later','old','undated']);
  expect(selectEvidence([undated,old,later],'summary','summary').sources.map(s=>s.id)).toEqual(['later','old','undated']);
 });
 it('adds the first and latest of the other records to a dated question, however many the patient added around them',()=>{
  const own=[...Array.from({length:8},(_,i)=>added(`old${i}`,'medicine',`2001-06-0${i+1}`)),...Array.from({length:8},(_,i)=>added(`new${i}`,'medicine',`2026-06-0${i+1}`))];
  const latest=withTemporalEvidence([...own,active],[],'what is my latest medicine',false);
  expect(latest.sources.map(s=>s.id).slice(0,7)).toEqual(['new7','new6','new5','new4','new3','new2','rx']);
  expect(latest.partial).toBe(false);
  const first=withTemporalEvidence([...own,active],[],'what was my first medicine',false);
  expect(first.sources.map(s=>s.id).slice(0,7)).toEqual(['old0','old1','old2','old3','old4','old5','rx']);
 });
});
describe('dated questions (first, earliest, latest)',()=>{
 const diagnosis=(id:string,date:string,condition:string)=>evidence({kind:'diagnosis',id,version:'1',title:condition,recordedAt:date,effectiveAt:date,
  provenance:'Clinician recorded condition',quality:'confirmed',fields:{condition,clinicalStatus:'active',verificationStatus:'confirmed'}});
 it('finds diagnoses for "first diagnosis" although no record contains the word "diagnosis"',()=>{
  const records=[diagnosis('new','2026-09-21','Iron deficiency anaemia'),diagnosis('old','2019-03-02','Synthetic asthma'),record('note','n','2018-01-01',{text:'Unrelated visit'})];
  const sources=selectEvidence(records,'condition','person first diagnosis').sources;
  expect(sources.map(s=>s.id)).toEqual(['old','new']);
 });
 it('reads the records the patient added by their type: a diagnosis for "first diagnosis", a visit, a test or a scan for dated questions about them',()=>{
  const entry=(id:string,type:string,date:string)=>evidence({kind:'patient_entry',id,version:'1',title:'Synthetic '+id,recordedAt:'2026-10-01',effectiveAt:date,
   provenance:'Record added by the patient, not checked by a health worker',quality:'patient reported',fields:{type,place:null,date,notes:null}});
  const added=[entry('own-dx','diagnosis','2012-05-01'),entry('own-visit','visit','2013-05-01'),entry('own-test','test','2014-05-01'),
   entry('own-scan','imaging','2015-05-01'),entry('own-medicine','medicine','2016-05-01'),entry('own-vaccine','vaccination','2017-05-01')];
  const records=[...added,diagnosis('dx','2019-03-02','Synthetic asthma')];
  expect(selectEvidence(records,'condition','person first diagnosis').sources.map(s=>s.id).sort()).toEqual(['dx','own-dx']);
  const dated=(question:string)=>withTemporalEvidence(records,[],question,false).sources.map(s=>s.id);
  expect(dated('what was my first diagnosis')).toEqual(['own-dx','dx']);
  expect(dated('when was my last visit')).toEqual(['own-visit']);
  expect(dated('when was my latest scan')).toEqual(['own-scan','own-test']);
  expect(dated('what was my first x-ray')).toEqual(['own-test','own-scan']);
  expect(dated('what is my latest medicine')).toEqual(['own-medicine']);
 });
 it('gives an empty selection, not unrelated records, when a named condition matches nothing',()=>{
  // 100 old visits and a diagnosis worded "type 2 diabetic": "diabetes" matches none of them, so the
  // answer must say nothing was found rather than cite unrelated records.
  const visits=Array.from({length:100},(_,i)=>record('note',`v${i}`,'2015-01-01',{text:'Routine visit'}));
  const selection=selectEvidence([...visits,diagnosis('dx','2025-01-01','Type 2 diabetic')],'condition','diabetes');
  expect(selection.sources).toEqual([]);
 });
 it.each([['What was this person first diagnosis','earliest'],['When did the asthma start?','earliest'],['latest prescription','latest'],
  ['Show the history of visits','timeline'],['What does this result say?',null],['What is my first name?',null],['What is my current address',null],
  ['Have I ever had malaria?',null],['What was my most recent blood test',  'latest'],['first recorded malaria diagnosis','earliest']])('reads %j as %j',(question,order)=>{
  expect(temporalOrder(question)).toBe(order);
 });
 it('adds the earliest and latest diagnoses from the given records only, in date order, on top of a search selection',()=>{
  const many=Array.from({length:40},(_,i)=>diagnosis(`d${String(i).padStart(2,'0')}`,`${2000+i}-01-01`,'Synthetic condition '+i));
  const searched=[record('note','hit','2026-10-01',{text:'Synthetic match'})];
  const result=withTemporalEvidence(many,searched,'what was the first diagnosis',false);
  expect(result.order).toBe('earliest');
  const ids=result.sources.map(s=>s.id);
  expect(ids.slice(0,6)).toEqual(many.slice(0,6).map(s=>s.id));
  expect(ids).toEqual(expect.arrayContaining(['d39','hit']));
  // Strictly in date order, so the model can trust position as well as dates.
  const dates=result.sources.map(s=>Date.parse(s.effectiveAt!));
  expect(dates).toEqual([...dates].sort((a,b)=>a-b));
  // Only records the reader was already allowed to read: nothing outside `many` and `searched`.
  const allowed=new Set([...many,...searched].map(s=>s.id));
  expect(result.sources.every(s=>allowed.has(s.id))).toBe(true);
  expect(result.sources).toHaveLength(13);
  // The earliest diagnoses were all read, so the earliest answer is not marked incomplete.
  expect(result.partial).toBe(false);
 });
 it('never lets large unrelated dated records push out the records that answer the question',()=>{
  const documents=Array.from({length:30},(_,i)=>evidence({kind:'document',id:`doc${i}`,version:'1',title:'Scanned page',
   recordedAt:`${1990+i}-01-01`,effectiveAt:`${1990+i}-01-01`,provenance:'Scanned',quality:'recorded',fields:{text:'x'.repeat(12000)}}));
  const notes=Array.from({length:5},(_,i)=>record('note',`m${i}`,`202${i}-01-01`,{text:'Malaria treated'}));
  const all=[...documents,...notes];
  const selected=selectEvidence(all,'condition','malaria');
  expect(selected.sources.map(s=>s.id).sort()).toEqual(notes.map(n=>n.id).sort());
  for(const question of ['Have I ever had malaria?','what was my first malaria diagnosis','my latest malaria test result','history of malaria']) {
   const result=withTemporalEvidence(all,selected.sources,question,selected.partial);
   expect(result.sources.map(s=>s.id)).toEqual(expect.arrayContaining(notes.map(n=>n.id)));
   expect(result.sources.reduce((n,s)=>n+s.content.length,0)).toBeLessThanOrEqual(90_000+5*60);
  }
  // A diagnosis question adds only records that state a diagnosis, never scanned documents.
  expect(withTemporalEvidence(all,selected.sources,'what was my first malaria diagnosis',false).sources.every(s=>s.kind!=='document')).toBe(true);
 });
 it('puts the newest first for "latest" and leaves other questions unchanged',()=>{
  const records=[diagnosis('a','2001-01-01','A'),diagnosis('b','2024-01-01','B')];
  expect(withTemporalEvidence(records,[],'my latest diagnosis',false).sources.map(s=>s.id)).toEqual(['b','a']);
  const plain=withTemporalEvidence(records,[records[0]!],'what does it mean',false);
  expect(plain).toEqual({sources:[records[0]],partial:false,order:null});
 });
 it('only reorders the selection for a history question, adding nothing',()=>{
  const records=[diagnosis('a','2001-01-01','A'),diagnosis('b','2024-01-01','B'),diagnosis('c','2010-01-01','C')];
  const result=withTemporalEvidence(records,[records[1]!,records[2]!],'history of my diagnoses',false);
  expect(result).toEqual({sources:[records[2],records[1]],partial:false,order:'timeline'});
 });
});

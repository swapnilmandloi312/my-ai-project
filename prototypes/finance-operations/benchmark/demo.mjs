import { evaluate } from './runner.mjs';
const report=evaluate();
console.log(JSON.stringify(report,null,2));
if (report.correct!==report.cases || report.unsafeApplied!==0) process.exitCode=1;

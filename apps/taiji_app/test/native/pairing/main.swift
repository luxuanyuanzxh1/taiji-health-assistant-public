import Foundation
let intent=PairingIntent()
var callback:((Bool,Bool)->Void)?, saves=0, outcome:PairingIntent.Outcome?
func start(){intent.connect(verify:{callback=$0},save:{saves+=1;return true},completion:{outcome=$0})}
start();intent.invalidate();callback?(true,true);precondition(saves==0 && outcome == .cancelled)
start();let older=callback;start();let newest=callback;newest?(true,true);older?(true,true);precondition(saves==1)
start();callback?(true,false);precondition(saves==1 && outcome == .unconfigured)
start();callback?(false,true);precondition(saves==1 && outcome == .rejected)
intent.connect(verify:{$0(true,true)},save:{false},completion:{outcome=$0});precondition(outcome == .saveFailed)
print("PASS disconnect and newer intent invalidate pending verification; unconfigured/rejected/save failure remain truthful")

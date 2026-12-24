const scale = () => relay();
const relay = () => scale;
const alias = scale;
function mul(value) {
  const q = 99;
  function nested() {
    const spare = () => value;
    return spare();
  }
  return value * alias() + nested() + hidden + q;
}
function unrelated() {
  return spare();
}
const spare = () => 1;
const s = node000;
const r = s;
const q = r;
const hidden = q;
function node000() {
  return node001();
}
function node001() {
  return node002();
}
function node002() {
  return node003();
}
function node003() {
  return node004();
}
function node004() {
  return node005();
}
function node005() {
  return node006();
}
function node006() {
  return node007();
}
function node007() {
  return node008();
}
function node008() {
  return node009();
}
function node009() {
  return node010();
}
function node010() {
  return node011();
}
function node011() {
  return node012();
}
function node012() {
  return node013();
}
function node013() {
  return node014();
}
function node014() {
  return node015();
}
function node015() {
  return node016();
}
function node016() {
  return node017();
}
function node017() {
  return node018();
}
function node018() {
  return node019();
}
function node019() {
  return node020();
}
function node020() {
  return node021();
}
function node021() {
  return node022();
}
function node022() {
  return node023();
}
function node023() {
  return node024();
}
function node024() {
  return node025();
}
function node025() {
  return node026();
}
function node026() {
  return node027();
}
function node027() {
  return node028();
}
function node028() {
  return node029();
}
function node029() {
  return node030();
}
function node030() {
  return node031();
}
function node031() {
  return node032();
}
function node032() {
  return node033();
}
function node033() {
  return node034();
}
function node034() {
  return node035();
}
function node035() {
  return node036();
}
function node036() {
  return node037();
}
function node037() {
  return node038();
}
function node038() {
  return node039();
}
function node039() {
  return node040();
}
function node040() {
  return node041();
}
function node041() {
  return node042();
}
function node042() {
  return node043();
}
function node043() {
  return node044();
}
function node044() {
  return node045();
}
function node045() {
  return node046();
}
function node046() {
  return node047();
}
function node047() {
  return node048();
}
function node048() {
  return node049();
}
function node049() {
  return node050();
}
function node050() {
  return node051();
}
function node051() {
  return node052();
}
function node052() {
  return node053();
}
function node053() {
  return node054();
}
function node054() {
  return node055();
}
function node055() {
  return node056();
}
function node056() {
  return node057();
}
function node057() {
  return node058();
}
function node058() {
  return node059();
}
function node059() {
  return node060();
}
function node060() {
  return node061();
}
function node061() {
  return node062();
}
function node062() {
  return node063();
}
function node063() {
  return node064();
}
function node064() {
  return node065();
}
function node065() {
  return node066();
}
function node066() {
  return node067();
}
function node067() {
  return node068();
}
function node068() {
  return node069();
}
function node069() {
  return node070();
}
function node070() {
  return node071();
}
function node071() {
  return node072();
}
function node072() {
  return node073();
}
function node073() {
  return node074();
}
function node074() {
  return node075();
}
function node075() {
  return node076();
}
function node076() {
  return node077();
}
function node077() {
  return node078();
}
function node078() {
  return node079();
}
function node079() {
  return node080();
}
function node080() {
  return node081();
}
function node081() {
  return node082();
}
function node082() {
  return node083();
}
function node083() {
  return node084();
}
function node084() {
  return node085();
}
function node085() {
  return node086();
}
function node086() {
  return node087();
}
function node087() {
  return node088();
}
function node088() {
  return node089();
}
function node089() {
  return node090();
}
function node090() {
  return node091();
}
function node091() {
  return node092();
}
function node092() {
  return node093();
}
function node093() {
  return node094();
}
function node094() {
  return node095();
}
function node095() {
  return node096();
}
function node096() {
  return node097();
}
function node097() {
  return node098();
}
function node098() {
  return node099();
}
function node099() {
  return node100();
}
function node100() {
  return node101();
}
function node101() {
  return node102();
}
function node102() {
  return node103();
}
function node103() {
  return node104();
}
function node104() {
  return node105();
}
function node105() {
  return node106();
}
function node106() {
  return node107();
}
function node107() {
  return node108();
}
function node108() {
  return node109();
}
function node109() {
  return node110();
}
function node110() {
  return node111();
}
function node111() {
  return node112();
}
function node112() {
  return node113();
}
function node113() {
  return node114();
}
function node114() {
  return node115();
}
function node115() {
  return node116();
}
function node116() {
  return node117();
}
function node117() {
  return node118();
}
function node118() {
  return node119();
}
function node119() {
  return node120();
}
function node120() {
  return node121();
}
function node121() {
  return node122();
}
function node122() {
  return node123();
}
function node123() {
  return node124();
}
function node124() {
  return node125();
}
function node125() {
  return node126();
}
function node126() {
  return node127();
}
function node127() {
  return node000();
}
export { mul as result, unrelated };

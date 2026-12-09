type choice = Waste | Sell of int64 | Vertical of int | Horizontal of int
type plan = Leaf of int * int * int64 option
          | Cut of string * int * int * int * plan * plan

let fail message = raise (Failure message)
let decimal text = String.length text > 0 && String.for_all (fun c -> c >= '0' && c <= '9') text
let dimension text =
  if not (decimal text) then fail "Dimensions must be integers from 1 to 100.";
  let value = int_of_string text in
  if value < 1 || value > 100 then fail "Dimensions must be from 1 to 100.";
  value

let words line =
  String.split_on_char ' ' (String.map (fun c -> if c = '\t' || c = '\r' then ' ' else c) line)
  |> List.filter (fun word -> word <> "")

let read_prices path =
  let channel = open_in path in
  let lines = Fun.protect ~finally:(fun () -> close_in_noerr channel) (fun () ->
    let rec collect result =
      match input_line channel with
      | line -> let fields = words line in collect (if fields = [] then result else fields :: result)
      | exception End_of_file -> List.rev result
    in collect []) in
  match lines with
  | [count] :: records ->
      if not (decimal count) then fail "Price count must be a nonnegative integer.";
      let count = int_of_string count in
      if List.length records <> count then fail "Price count does not match the records.";
      let table = Hashtbl.create (max 1 count) in
      List.iter (function
        | [w; h; price] ->
            let w, h = dimension w, dimension h in
            if not (decimal price) then fail "Prices must be nonnegative integers.";
            let price = Int64.of_string price in
            if Hashtbl.mem table (w,h) then fail "Duplicate rectangle dimensions.";
            Hashtbl.add table (w,h) price
        | _ -> fail "Each price record must contain width height price.") records;
      table
  | _ -> fail "The file must start with the number of price records."

let add a b =
  if a > Int64.sub Int64.max_int b then fail "The optimal revenue exceeds the 64-bit range.";
  Int64.add a b

let solve width height prices =
  let values = Array.make_matrix (width+1) (height+1) 0L in
  let choices = Array.make_matrix (width+1) (height+1) Waste in
  for w = 1 to width do
    for h = 1 to height do
      (match Hashtbl.find_opt prices (w,h) with
       | Some price -> values.(w).(h) <- price; choices.(w).(h) <- Sell price
       | None -> ());
      let improve value choice =
        if value > values.(w).(h) then begin
          values.(w).(h) <- value; choices.(w).(h) <- choice
        end in
      for x = 1 to w-1 do
        improve (add values.(x).(h) values.(w-x).(h)) (Vertical x)
      done;
      for y = 1 to h-1 do
        improve (add values.(w).(y) values.(w).(h-y)) (Horizontal y)
      done
    done
  done;
  let rec restore w h = match choices.(w).(h) with
    | Waste -> Leaf (w,h,None)
    | Sell price -> Leaf (w,h,Some price)
    | Vertical x -> Cut ("VERTICAL",w,h,x,restore x h,restore (w-x) h)
    | Horizontal y -> Cut ("HORIZONTAL",w,h,y,restore w y,restore w (h-y)) in
  values.(width).(height), restore width height

let rec print_plan depth plan =
  let indent = String.make (2*depth) ' ' in
  match plan with
  | Leaf (w,h,None) -> Printf.printf "%sWASTE %dx%d\n" indent w h
  | Leaf (w,h,Some price) -> Printf.printf "%sSELL %dx%d price=%Ld\n" indent w h price
  | Cut (direction,w,h,position,left,right) ->
      Printf.printf "%sCUT_%s %dx%d at=%d\n" indent direction w h position;
      print_plan (depth+1) left; print_plan (depth+1) right

let rec leaves = function
  | Leaf (w,h,price) -> [w,h,price]
  | Cut (_,_,_,_,left,right) -> leaves left @ leaves right

let run () =
  if Array.length Sys.argv = 2 && Sys.argv.(1) = "--help" then
    print_endline "Usage: cutting.exe <prices.txt> <width 1..100> <height 1..100>"
  else begin
    if Array.length Sys.argv <> 4 then fail "Usage: cutting.exe <prices.txt> <width> <height>";
    let width, height = dimension Sys.argv.(2), dimension Sys.argv.(3) in
    let prices = read_prices Sys.argv.(1) in
    let revenue, plan = solve width height prices in
    Printf.printf "Blank: %d x %d\nRevenue: %Ld\nPlan:\n" width height revenue;
    print_plan 0 plan;
    print_endline "Pieces (type, width, height, price):";
    let pieces = leaves plan in
    List.iter (fun (w,h,price) -> match price with
      | None -> Printf.printf "WASTE\t%d\t%d\t0\n" w h
      | Some value -> Printf.printf "SELL\t%d\t%d\t%Ld\n" w h value) pieces;
    Printf.printf "Total area: %d\n" (List.fold_left (fun area (w,h,_) -> area+w*h) 0 pieces)
  end

let () =
  try run () with
  | Failure message | Sys_error message | Invalid_argument message ->
      Printf.eprintf "Error: %s\n" message; exit 2

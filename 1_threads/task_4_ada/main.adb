with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Integer_Text_IO;
with Ada.Numerics.Generic_Elementary_Functions;
with Ada.Strings;
with Ada.Strings.Fixed;
with Ada.Text_IO;

procedure Main is
   use Ada.Text_IO;
   subtype Real is Long_Long_Float;
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Real);
   package Real_IO is new Ada.Text_IO.Float_IO (Real);
   Epsilon : constant Real := 1.0E-9;
   Limit   : constant Real := 1.0E6;
   Tab     : constant Character := Character'Val (9);

   type Point is record
      X, Y : Real;
   end record;
   type Segment is record
      First, Last : Point;
   end record;
   type Circle is record
      Center : Point;
      Radius : Real;
   end record;
   type Point_List is array (1 .. 2) of Point;
   type Intersection is record
      Count  : Natural range 0 .. 2 := 0;
      Points : Point_List := (others => (X => 0.0, Y => 0.0));
   end record;
   type Segment_Array is array (Positive range <>) of Segment;
   type Result_Array is array (Positive range <>) of Intersection;

   function Number (Value : Integer) return String is
     (Ada.Strings.Fixed.Trim (Integer'Image (Value), Ada.Strings.Both));

   function Close (A, B : Real) return Boolean is
     (abs (A - B) <= Epsilon * Real'Max (1.0, Real'Max (abs A, abs B)));

   procedure Check_Token_End (File : File_Type) is
      Next : Character;
      At_Line_End : Boolean;
   begin
      if not End_Of_File (File) then
         Look_Ahead (File, Next, At_Line_End);
         if not At_Line_End and then Next /= ' ' and then Next /= Tab
           and then Next /= Character'Val (13)
         then
            raise Data_Error with "Numeric values must be separated by whitespace.";
         end if;
      end if;
   end Check_Token_End;

   procedure Read_Real (File : File_Type; Value : out Real) is
   begin
      Real_IO.Get (File, Value);
      Check_Token_End (File);
      if not Value'Valid
        or else not (Value >= -Limit and then Value <= Limit)
      then
         raise Data_Error with "Coordinates must be finite and within +/-1000000.";
      end if;
   end Read_Real;

   function Intersect (Item : Segment; Shape : Circle) return Intersection is
      Result : Intersection;
      DX : constant Real := Item.Last.X - Item.First.X;
      DY : constant Real := Item.Last.Y - Item.First.Y;
      FX : constant Real := Item.First.X - Shape.Center.X;
      FY : constant Real := Item.First.Y - Shape.Center.Y;
      A  : constant Real := DX * DX + DY * DY;
      B  : constant Real := 2.0 * (FX * DX + FY * DY);
      Length, Distance, Discriminant, Middle, Offset, Tolerance : Real;

      procedure Add_Root (T : Real) is
         T_Tolerance : constant Real := Tolerance / Length;
         Clamped : Real;
         Candidate : Point;
         Point_Tolerance : constant Real := Epsilon * Real'Max (1.0, Shape.Radius);
      begin
         if T < -T_Tolerance or else T > 1.0 + T_Tolerance then
            return;
         end if;
         Clamped := Real'Max (0.0, Real'Min (1.0, T));
         Candidate := (Item.First.X + Clamped * DX, Item.First.Y + Clamped * DY);
         for Index in 1 .. Result.Count loop
            if abs (Candidate.X - Result.Points (Index).X) <= Point_Tolerance
              and then abs (Candidate.Y - Result.Points (Index).Y) <= Point_Tolerance
            then
               return;
            end if;
         end loop;
         Result.Count := Result.Count + 1;
         Result.Points (Result.Count) := Candidate;
      end Add_Root;
   begin
      if A = 0.0 then
         Distance := Math.Sqrt (FX * FX + FY * FY);
         if Close (Distance, Shape.Radius) then
            Result.Count := 1;
            Result.Points (1) := Item.First;
         end if;
         return Result;
      end if;

      Length := Math.Sqrt (A);
      Distance := abs (FX * DY - FY * DX) / Length;
      Tolerance := Epsilon * Real'Max (1.0, Real'Max (Shape.Radius, Distance));
      if Distance > Shape.Radius then
         if Distance - Shape.Radius > Tolerance then
            return Result;
         end if;
         Discriminant := 0.0;
      else
         -- Equivalent to B**2 - 4*A*C, with less cancellation for long segments.
         Discriminant := 4.0 * A * (Shape.Radius - Distance) * (Shape.Radius + Distance);
      end if;
      Middle := -B / (2.0 * A);
      Offset := Math.Sqrt (Discriminant) / (2.0 * A);
      Add_Root (Middle - Offset);
      Add_Root (Middle + Offset);
      return Result;
   end Intersect;

   procedure Find_Parallel
     (Items : Segment_Array; Shape : Circle; Requested : Positive;
      Results : out Result_Array; Workers_Used : out Natural)
   is
      protected Errors is
         procedure Mark;
         function Seen return Boolean;
      private
         Failed : Boolean := False;
      end Errors;
      protected body Errors is
         procedure Mark is
         begin
            Failed := True;
         end Mark;
         function Seen return Boolean is (Failed);
      end Errors;

      task type Worker is
         entry Start (First : Positive; Stride : Positive);
      end Worker;
      task body Worker is
         Index : Positive := 1;
         Step  : Positive := 1;
      begin
         accept Start (First : Positive; Stride : Positive) do
            Index := First;
            Step := Stride;
         end Start;
         loop
            -- Different tasks write only their own result elements.
            Results (Index) := Intersect (Items (Index), Shape);
            exit when Items'Last - Index < Step;
            Index := Index + Step;
         end loop;
      exception
         when others =>
            Errors.Mark;
      end Worker;
      type Worker_Array is array (Positive range <>) of Worker;
   begin
      Workers_Used := Natural'Min (Requested, Items'Length);
      if Workers_Used = 0 then
         return;
      end if;
      declare
         Jobs : Worker_Array (1 .. Workers_Used);
      begin
         for Index in Jobs'Range loop
            Jobs (Index).Start (Index, Workers_Used);
         end loop;
      end; -- Leaving this block waits for all dependent tasks.
      if Errors.Seen then
         raise Program_Error with "A worker task failed.";
      end if;
   end Find_Parallel;

   function Same (First, Second : Result_Array) return Boolean is
   begin
      if First'Length /= Second'Length then
         return False;
      end if;
      for Index in First'Range loop
         if First (Index).Count /= Second (Index).Count then
            return False;
         end if;
         for P in 1 .. First (Index).Count loop
            if not Close (First (Index).Points (P).X, Second (Index).Points (P).X)
              or else not Close (First (Index).Points (P).Y, Second (Index).Points (P).Y)
            then
               return False;
            end if;
         end loop;
      end loop;
      return True;
   end Same;

   procedure Usage is
   begin
      Put_Line ("Usage: intersections.exe <segments.txt> <tasks>");
      Put_Line ("File: center_x center_y radius, segment_count, then x1 y1 x2 y2 per segment.");
      Put_Line ("Radius and task count must be positive.");
   end Usage;
begin
   if Ada.Command_Line.Argument_Count = 1
     and then Ada.Command_Line.Argument (1) = "--help"
   then
      Usage;
      return;
   end if;
   if Ada.Command_Line.Argument_Count /= 2 then
      Usage;
      Ada.Command_Line.Set_Exit_Status (2);
      return;
   end if;

   declare
      Input : File_Type;
      Shape : Circle;
      Count : Integer;
      Requested : Positive;
      Workers_Used : Natural;
   begin
      begin
         Requested := Positive'Value (Ada.Command_Line.Argument (2));
      exception
         when Constraint_Error =>
            raise Data_Error with "Task count must be a positive integer.";
      end;
      Open (Input, In_File, Ada.Command_Line.Argument (1));
      Read_Real (Input, Shape.Center.X);
      Read_Real (Input, Shape.Center.Y);
      Read_Real (Input, Shape.Radius);
      if Shape.Radius <= 0.0 then
         raise Data_Error with "Radius must be positive.";
      end if;
      Ada.Integer_Text_IO.Get (Input, Count);
      Check_Token_End (Input);
      if Count < 0 then
         raise Data_Error with "Segment count cannot be negative.";
      end if;
      declare
         Items : Segment_Array (1 .. Count);
         Sequential, Parallel : Result_Array (1 .. Count);
      begin
         for Item of Items loop
            Read_Real (Input, Item.First.X);
            Read_Real (Input, Item.First.Y);
            Read_Real (Input, Item.Last.X);
            Read_Real (Input, Item.Last.Y);
         end loop;
         while not End_Of_File (Input) loop
            declare
               Tail : constant String := Get_Line (Input);
            begin
               for C of Tail loop
                  if C /= ' ' and then C /= Tab and then C /= Character'Val (13) then
                     raise Data_Error with "Unexpected data after the last segment.";
                  end if;
               end loop;
            end;
         end loop;
         Close (Input);

         for Index in Items'Range loop
            Sequential (Index) := Intersect (Items (Index), Shape);
         end loop;
         Find_Parallel (Items, Shape, Requested, Parallel, Workers_Used);
         Put_Line ("Segments: " & Number (Count));
         Put_Line ("Tasks requested: " & Number (Requested) & "; workers used: " & Number (Workers_Used));
         Put_Line ("segment" & Tab & "count" & Tab & "intersection coordinates");
         for Index in Parallel'Range loop
            Put (Number (Index) & Tab & Number (Parallel (Index).Count));
            for P in 1 .. Parallel (Index).Count loop
               Put (Tab);
               Real_IO.Put (Parallel (Index).Points (P).X, Fore => 1, Aft => 12, Exp => 0);
               Put (Tab);
               Real_IO.Put (Parallel (Index).Points (P).Y, Fore => 1, Aft => 12, Exp => 0);
            end loop;
            New_Line;
         end loop;
         if Same (Sequential, Parallel) then
            Put_Line ("Comparison: PASS");
         else
            Put_Line ("Comparison: FAIL");
            Ada.Command_Line.Set_Exit_Status (1);
         end if;
      end;
   exception
      when Error : others =>
         if Is_Open (Input) then
            Close (Input);
         end if;
         Put_Line (Standard_Error, "Error: " & Ada.Exceptions.Exception_Message (Error));
         Ada.Command_Line.Set_Exit_Status (2);
   end;
end Main;
